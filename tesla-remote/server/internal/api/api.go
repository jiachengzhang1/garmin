// Package api is the HTTPS front door the watch talks to.
//
//	POST /v1/pair         {"code":"123456","name":"fr970"}   (no signature; the code is the proof)
//	GET  /v1/status       signed → features + last known status (never wakes the car) + VIN
//	POST /v1/commands     signed, body {"p":"cmd=lock"} → 202 {"job":"…"}
//	GET  /v1/jobs/{id}    signed → {"s":state,"e":code,"st":status}
//	POST /v1/events       signed, body {"p":"ev=unlock&at=<unix>&st=ok|sent"}: the watch reports a
//	                      Bluetooth lock/unlock it did without the phone (log + email)
//	POST /v1/debug        signed, body {"p":"line\nline…"}: the watch's Bluetooth debug log,
//	                      written to the API log as event "watch_debug" (log only, never acts)
package api

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"tesla-remote/server/internal/auth"
	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/notify"
	"tesla-remote/server/internal/seal"
	"tesla-remote/server/internal/store"
	"tesla-remote/server/internal/tesla"
)

// DevicePurpose binds sealed device secrets to their use.
const DevicePurpose = "device-secret"

// Dispatcher starts a job in the background.
type Dispatcher interface {
	Dispatch(ctx context.Context, jobID string) error
}

// Server handles watch requests.
type Server struct {
	Store      store.Store
	Sealer     seal.Sealer
	Car        tesla.Car
	Features   features.Set
	Dispatcher Dispatcher
	Notifier   notify.Notifier
	Log        *slog.Logger
	Now        func() time.Time

	// PublicKeyPEM is the car key's PUBLIC half, served at PublicKeyPath for
	// Tesla. Empty = route returns 404. Validated at startup.
	PublicKeyPEM []byte

	// VIN is sent to paired watches in /v1/status so they can find the car
	// over Bluetooth (phone-free lock/unlock). Only signed requests see it.
	VIN string

	CommandsPerHour       int // per watch, default 30
	GlobalCommandsPerHour int // all watches together, default 40 (caps Tesla wake-up costs)
	ReadsPerHour          int // per watch, default 900 (job polling every 2 s adds up)

	// Decrypted device secrets, kept briefly in memory so repeated requests
	// (job polling, or a stranger replaying a known device id) don't each
	// cost a KMS call. The device record is still read on EVERY request, so
	// revoking a watch takes effect immediately.
	secretMu    sync.Mutex
	secretCache map[string]cachedSecret
}

type cachedSecret struct {
	sealed string
	secret []byte
	until  time.Time
}

const secretCacheTTL = 10 * time.Minute

func (s *Server) deviceSecret(ctx context.Context, dev *store.Device) ([]byte, error) {
	s.secretMu.Lock()
	if c, ok := s.secretCache[dev.ID]; ok && c.sealed == string(dev.SealedSecret) && s.now().Before(c.until) {
		s.secretMu.Unlock()
		return c.secret, nil
	}
	s.secretMu.Unlock()
	secret, err := s.Sealer.Open(ctx, DevicePurpose, dev.SealedSecret)
	if err != nil {
		return nil, err
	}
	s.secretMu.Lock()
	if s.secretCache == nil {
		s.secretCache = map[string]cachedSecret{}
	}
	s.secretCache[dev.ID] = cachedSecret{sealed: string(dev.SealedSecret), secret: secret, until: s.now().Add(secretCacheTTL)}
	s.secretMu.Unlock()
	return secret, nil
}

const maxBody = 2048

// PublicKeyPath is where Tesla looks for an app's public key.
const PublicKeyPath = "/.well-known/appspecific/com.tesla.3p.public-key.pem"

var (
	jobPathRe = regexp.MustCompile(`^/v1/jobs/([0-9a-f]{32})$`)
	nameRe    = regexp.MustCompile(`[^A-Za-z0-9 _.-]`)
)

func (s *Server) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func fail(w http.ResponseWriter, code int, e string) { writeJSON(w, code, map[string]string{"e": e}) }

// ServeHTTP routes requests.
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxBody)
	switch {
	case r.Method == http.MethodGet && r.URL.Path == PublicKeyPath && len(s.PublicKeyPEM) > 0:
		w.Header().Set("Content-Type", "application/x-pem-file")
		w.Header().Set("Cache-Control", "public, max-age=3600")
		_, _ = w.Write(s.PublicKeyPEM)
	case r.Method == http.MethodPost && r.URL.Path == "/v1/pair":
		s.pair(w, r)
	case r.Method == http.MethodGet && r.URL.Path == "/v1/status":
		s.signed(w, r, "", s.status)
	case r.Method == http.MethodPost && r.URL.Path == "/v1/commands":
		var body struct {
			P string `json:"p"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || len(body.P) > 512 {
			fail(w, http.StatusBadRequest, "bad_request")
			return
		}
		s.signed(w, r, body.P, func(w http.ResponseWriter, r *http.Request, dev *store.Device) {
			s.command(w, r, dev, body.P)
		})
	case r.Method == http.MethodPost && r.URL.Path == "/v1/events":
		var body struct {
			P string `json:"p"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || len(body.P) > 128 {
			fail(w, http.StatusBadRequest, "bad_request")
			return
		}
		s.signed(w, r, body.P, func(w http.ResponseWriter, r *http.Request, dev *store.Device) {
			s.event(w, r, dev, body.P)
		})
	case r.Method == http.MethodPost && r.URL.Path == "/v1/debug":
		var body struct {
			P string `json:"p"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || len(body.P) > MaxDebugBytes {
			fail(w, http.StatusBadRequest, "bad_request")
			return
		}
		s.signed(w, r, body.P, func(w http.ResponseWriter, r *http.Request, dev *store.Device) {
			s.debug(w, r, dev, body.P)
		})
	case r.Method == http.MethodGet && jobPathRe.MatchString(r.URL.Path):
		s.signed(w, r, "", s.job)
	default:
		fail(w, http.StatusNotFound, "not_found")
	}
}

// reject logs an auth failure in a fixed format.
//   - "auth_probe": anonymous noise (no/garbled headers, unknown device, stale).
//     The public internet does this all the time; counted, never emailed.
//   - "auth_rejected": a REAL device id with a wrong signature, or a replay.
//     That means someone has a device id and is trying: the alarm emails you.
func (s *Server) reject(w http.ResponseWriter, r *http.Request, reason error, dev string) {
	event := "auth_rejected"
	if errors.Is(reason, auth.ErrMissing) || errors.Is(reason, auth.ErrMalformed) ||
		errors.Is(reason, auth.ErrNoDevice) || errors.Is(reason, auth.ErrStale) {
		event = "auth_probe"
	}
	s.Log.Warn("auth rejected", "event", event, "reason", reason.Error(), "device", dev,
		"path", r.URL.Path, "ip", r.Header.Get("X-Forwarded-For"))
	code := "auth"
	if errors.Is(reason, auth.ErrStale) {
		code = "clock" // watch clock is off; tell the user rather than "re-pair"
	}
	fail(w, http.StatusUnauthorized, code)
}

type handler func(http.ResponseWriter, *http.Request, *store.Device)

// signed checks the request signature, freshness, nonce and device before
// calling next. Order: cheap checks first, store lookups last.
func (s *Server) signed(w http.ResponseWriter, r *http.Request, payload string, next handler) {
	ctx := r.Context()
	sg, err := auth.Parse(r.Header.Get)
	if err != nil {
		s.reject(w, r, err, "")
		return
	}
	if err := auth.CheckTime(sg.Timestamp, s.now()); err != nil {
		s.reject(w, r, err, sg.DeviceID)
		return
	}
	dev, err := s.Store.GetDevice(ctx, sg.DeviceID)
	if err != nil {
		s.Log.Error("get device", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	if dev == nil {
		s.reject(w, r, auth.ErrNoDevice, sg.DeviceID)
		return
	}
	secret, err := s.deviceSecret(ctx, dev)
	if err != nil {
		s.Log.Error("open device secret", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	if err := auth.Verify(secret, sg, r.Method, r.URL.Path, payload); err != nil {
		s.reject(w, r, err, sg.DeviceID)
		return
	}
	// Only after a valid signature do we spend a write on the nonce.
	fresh, err := s.Store.UseNonce(ctx, sg.DeviceID, sg.Nonce, s.now().Add(2*auth.MaxSkew))
	if err != nil {
		s.Log.Error("use nonce", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	if !fresh {
		s.reject(w, r, auth.ErrReplay, sg.DeviceID)
		return
	}
	next(w, r, dev)
}

func (s *Server) overLimit(ctx context.Context, dev, kind string, limit int) bool {
	hour := s.now().UTC().Format("2006010215")
	n, err := s.Store.Incr(ctx, "rate#"+dev+"#"+kind+"#"+hour, s.now().Add(2*time.Hour))
	if err != nil {
		s.Log.Error("rate counter", "err", err)
		return true // fail closed
	}
	return n > limit
}

func orDefault(v, d int) int {
	if v <= 0 {
		return d
	}
	return v
}

func (s *Server) pair(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	var body struct {
		Code string `json:"code"`
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil || !auth.ValidPairCodeFormat(body.Code) {
		fail(w, http.StatusBadRequest, "bad_request")
		return
	}
	p, err := s.Store.GetPairing(ctx)
	if err != nil {
		s.Log.Error("get pairing", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	if p == nil || s.now().After(p.ExpiresAt) {
		s.Log.Warn("pair without active code", "event", "auth_probe", "reason", "no_pairing")
		fail(w, http.StatusForbidden, "no_pairing")
		return
	}
	// Count the attempt BEFORE comparing, so guesses are always limited.
	if err := s.Store.AddPairingAttempt(ctx, auth.PairMaxAttempts); err != nil {
		if errors.Is(err, store.ErrLocked) {
			s.Log.Warn("pairing locked", "event", "auth_rejected", "reason", "pair_locked")
			subject, msg := pairLockedEmail(p.Test, s.now())
			_ = s.Notifier.Notify(ctx, subject, msg)
			fail(w, http.StatusForbidden, "locked")
			return
		}
		fail(w, http.StatusForbidden, "no_pairing")
		return
	}
	if !auth.PairCodeMatches(body.Code, p.CodeHash) {
		s.Log.Warn("wrong pairing code", "event", "auth_rejected", "reason", "bad_code")
		fail(w, http.StatusForbidden, "bad_code")
		return
	}
	if err := s.Store.ConsumePairing(ctx); err != nil {
		fail(w, http.StatusForbidden, "no_pairing") // someone else used it first
		return
	}
	id, err := auth.NewDeviceID()
	if err != nil {
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	secret, err := auth.NewSecret()
	if err != nil {
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	sealed, err := s.Sealer.Seal(ctx, DevicePurpose, secret)
	if err != nil {
		s.Log.Error("seal secret", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	name := strings.TrimSpace(nameRe.ReplaceAllString(body.Name, ""))
	if len(name) > 32 {
		name = name[:32]
	}
	if err := s.Store.PutDevice(ctx, store.Device{ID: id, Name: name, SealedSecret: sealed, CreatedAt: s.now()}); err != nil {
		s.Log.Error("put device", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	s.Log.Info("device paired", "event", "device_paired", "device", id, "name", name)
	subject, msg := pairedEmail(p.Test, name, id, s.now())
	_ = s.Notifier.Notify(ctx, subject, msg)
	writeJSON(w, http.StatusOK, map[string]string{"id": id, "secret": base64.StdEncoding.EncodeToString(secret)})
}

func (s *Server) status(w http.ResponseWriter, r *http.Request, dev *store.Device) {
	ctx := r.Context()
	if s.overLimit(ctx, dev.ID, "read", orDefault(s.ReadsPerHour, 900)) {
		fail(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	var best *tesla.Status
	if b, _ := s.Store.GetBlob(ctx, store.BlobStatus); len(b) > 0 {
		var st tesla.Status
		if json.Unmarshal(b, &st) == nil {
			best = &st
		}
	}
	// Ask Tesla at most once a minute (each ask is a paid data request);
	// otherwise answer from our stored copy.
	fresh := false
	if b, _ := s.Store.GetBlob(ctx, store.BlobStatusChecked); len(b) > 0 {
		if t, err := time.Parse(time.RFC3339, string(b)); err == nil && s.now().Sub(t) < time.Minute {
			fresh = true
		}
	}
	if fresh {
		writeJSON(w, http.StatusOK, s.statusReply(best))
		return
	}
	_ = s.Store.PutBlob(ctx, store.BlobStatusChecked, []byte(s.now().UTC().Format(time.RFC3339)))
	// Tesla's cached copy: free of wake-ups. Keep whichever is newer.
	if raw, err := s.Car.CachedData(ctx); err == nil {
		if st, err := tesla.Trim(raw, false); err == nil && (best == nil || st.At >= best.At) {
			best = &st
			if b, err := json.Marshal(st); err == nil {
				_ = s.Store.PutBlob(ctx, store.BlobStatus, b)
			}
		}
	} else {
		s.Log.Info("cached data unavailable", "err", err)
	}
	writeJSON(w, http.StatusOK, s.statusReply(best))
}

func (s *Server) statusReply(st *tesla.Status) map[string]any {
	out := map[string]any{"f": s.Features.List(), "st": st}
	if s.VIN != "" {
		out["vin"] = s.VIN
	}
	return out
}

func (s *Server) command(w http.ResponseWriter, r *http.Request, dev *store.Device, payload string) {
	ctx := r.Context()
	vals, err := url.ParseQuery(payload)
	if err != nil {
		fail(w, http.StatusBadRequest, "bad_request")
		return
	}
	spec, ok := features.Lookup(vals.Get("cmd"))
	if !ok {
		s.Log.Warn("unknown command", "event", "command_refused", "device", dev.ID, "cmd", vals.Get("cmd"))
		fail(w, http.StatusBadRequest, "unknown_command")
		return
	}
	if !s.Features.Allows(spec) {
		s.Log.Warn("disabled command", "event", "command_refused", "device", dev.ID, "cmd", spec.Name)
		fail(w, http.StatusForbidden, "disabled")
		return
	}
	if _, err := spec.Validate(vals); err != nil {
		fail(w, http.StatusBadRequest, "bad_args")
		return
	}
	if s.overLimit(ctx, dev.ID, "cmd", orDefault(s.CommandsPerHour, 30)) ||
		s.overLimit(ctx, "all", "cmd", orDefault(s.GlobalCommandsPerHour, 40)) {
		s.Log.Warn("rate limited", "event", "rate_limited", "device", dev.ID)
		fail(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	idb := make([]byte, 16)
	if _, err := rand.Read(idb); err != nil {
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	now := s.now()
	job := store.Job{ID: hex.EncodeToString(idb), DeviceID: dev.ID, Command: spec.Name, Payload: payload,
		State: store.JobQueued, CreatedAt: now, UpdatedAt: now}
	if err := s.Store.PutJob(ctx, job); err != nil {
		s.Log.Error("put job", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	if err := s.Dispatcher.Dispatch(ctx, job.ID); err != nil {
		s.Log.Error("dispatch", "err", err)
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	s.Log.Info("command accepted", "event", "command_accepted", "device", dev.ID, "cmd", spec.Name, "job", job.ID)
	writeJSON(w, http.StatusAccepted, map[string]string{"job": job.ID})
}

// Bluetooth actions the watch may report. Reports only record and alert;
// they never make the car do anything.
var bleEvents = map[string]bool{"lock": true, "unlock": true}

// MaxEventAge: older reports are refused (the watch keeps at most 20 anyway).
const MaxEventAge = 14 * 24 * time.Hour

// event records a lock/unlock the watch did directly over Bluetooth (no
// phone, so the server didn't see it), and emails you about unlocks, so
// every unlock still reaches you, just later.
func (s *Server) event(w http.ResponseWriter, r *http.Request, dev *store.Device, payload string) {
	ctx := r.Context()
	vals, err := url.ParseQuery(payload)
	if err != nil {
		fail(w, http.StatusBadRequest, "bad_request")
		return
	}
	ev := vals.Get("ev")
	at, err := strconv.ParseInt(vals.Get("at"), 10, 64)
	st := vals.Get("st") // "ok": the car confirmed it; "sent": sent, never confirmed
	if st == "" {
		st = "ok" // older watch builds
	}
	if !bleEvents[ev] || err != nil || (st != "ok" && st != "sent") {
		fail(w, http.StatusBadRequest, "bad_event")
		return
	}
	when := time.Unix(at, 0).UTC()
	now := s.now()
	if when.After(now.Add(5*time.Minute)) || now.Sub(when) > MaxEventAge {
		fail(w, http.StatusBadRequest, "bad_time")
		return
	}
	if s.overLimit(ctx, dev.ID, "event", 60) {
		fail(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	s.Log.Info("bluetooth action reported", "event", "ble_action", "device", dev.ID, "cmd", ev,
		"status", st, "at", when.Format(time.RFC3339))
	switch {
	case ev == "unlock" && st == "ok":
		_ = s.Notifier.Notify(ctx, "car unlocked by watch (Bluetooth)", fmt.Sprintf(
			"Watch %s unlocked your car directly over Bluetooth at %s UTC (reported when it reconnected to the phone). "+
				"If this wasn't you, delete the watch's key in the car: Controls > Locks.", dev.ID, when.Format("2006-01-02 15:04")))
	case ev == "unlock":
		_ = s.Notifier.Notify(ctx, "car MAY have been unlocked by watch (Bluetooth)", fmt.Sprintf(
			"Watch %s sent an unlock over Bluetooth at %s UTC, but the car never confirmed it. Check the car in the Tesla app. "+
				"If this wasn't you, delete the watch's key in the car: Controls > Locks.", dev.ID, when.Format("2006-01-02 15:04")))
	case st == "sent":
		_ = s.Notifier.Notify(ctx, "car lock NOT confirmed (Bluetooth)", fmt.Sprintf(
			"Watch %s sent a lock over Bluetooth at %s UTC, but the car never confirmed it. Check the car is locked (Tesla app).",
			dev.ID, when.Format("2006-01-02 15:04")))
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// Debug log uploads: limits per request and per hour.
const (
	MaxDebugBytes    = 1800 // fits the 2 KB body limit with JSON escaping
	MaxDebugLines    = 60
	MaxDebugLineLen  = 160
	DebugUploadsHour = 30
)

// cleanDebug keeps printable ASCII only (no control characters, so a line
// can't fake log structure or terminal escapes), cuts long lines and caps
// the count. Empty lines are dropped.
func cleanDebug(p string) []string {
	var out []string
	for _, line := range strings.Split(p, "\n") {
		b := make([]byte, 0, len(line))
		for i := 0; i < len(line) && len(b) < MaxDebugLineLen; i++ {
			if c := line[i]; c >= 0x20 && c <= 0x7e {
				b = append(b, c)
			}
		}
		if len(b) > 0 {
			out = append(out, string(b))
		}
		if len(out) == MaxDebugLines {
			break
		}
	}
	return out
}

// debug writes the watch's Bluetooth debug log (steps, sizes, timings,
// error codes; the watch never logs keys or the VIN) to the API log, so you
// can read it with `make watch-log` instead of photographing the watch.
// It only logs: it never acts, and never emails.
func (s *Server) debug(w http.ResponseWriter, r *http.Request, dev *store.Device, payload string) {
	if s.overLimit(r.Context(), dev.ID, "debug", DebugUploadsHour) {
		fail(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	lines := cleanDebug(payload)
	s.Log.Info("watch debug log", "event", "watch_debug", "device", dev.ID, "lines", lines)
	writeJSON(w, http.StatusOK, map[string]int{"n": len(lines)})
}

func (s *Server) job(w http.ResponseWriter, r *http.Request, dev *store.Device) {
	ctx := r.Context()
	if s.overLimit(ctx, dev.ID, "read", orDefault(s.ReadsPerHour, 900)) {
		fail(w, http.StatusTooManyRequests, "rate_limited")
		return
	}
	id := jobPathRe.FindStringSubmatch(r.URL.Path)[1]
	j, err := s.Store.GetJob(ctx, id)
	if err != nil {
		fail(w, http.StatusInternalServerError, "server")
		return
	}
	if j == nil || j.DeviceID != dev.ID { // can't read other devices' jobs
		fail(w, http.StatusNotFound, "not_found")
		return
	}
	out := map[string]any{"s": j.State}
	if j.Error != "" {
		out["e"] = j.Error
	}
	if len(j.Status) > 0 {
		out["st"] = json.RawMessage(j.Status)
	}
	writeJSON(w, http.StatusOK, out)
}

// pairLockedEmail says plainly that the guesses were BLOCKED: nothing was paired.
func pairLockedEmail(test bool, at time.Time) (subject, msg string) {
	when := at.UTC().Format("2006-01-02 15:04") + " UTC"
	if test {
		return "security test: pairing attempt blocked (as expected)",
			"The security test (`make security`) tried wrong pairing codes on purpose at " + when + ". " +
				"The server refused them all and cancelled the code, as it should. Nothing was paired. No action needed."
	}
	return "BLOCKED: wrong pairing codes tried",
		"Someone tried " + fmt.Sprint(auth.PairMaxAttempts) + " wrong pairing codes at " + when + ". " +
			"All were refused and the pairing code is now cancelled, so nothing was paired. Your car and watch are not affected.\n\n" +
			"If you were pairing your watch and mistyped the code: run `admin pair` again for a new code.\n" +
			"If you weren't pairing anything: someone was guessing. They were stopped; no action needed."
}

// pairedEmail says plainly that a watch WAS added and can now control the car.
func pairedEmail(test bool, name, id string, at time.Time) (subject, msg string) {
	when := at.UTC().Format("2006-01-02 15:04") + " UTC"
	revoke := "make admin ARGS='revoke " + id + "'"
	if test {
		return "security test: temporary watch added",
			"The security test (`make security`) added a temporary watch (" + id + ") at " + when + " to check signed requests. " +
				"The test removes it when it ends, about a minute later. No action needed.\n\n" +
				"If you didn't run the test, remove it now: " + revoke
	}
	return "NEW WATCH ADDED: " + name,
		"A new watch was added at " + when + " and can now control your car.\n" +
			"Name: " + name + "\nID: " + id + "\n\n" +
			"If this was you pairing your watch: no action needed.\n" +
			"If not: remove it now with " + revoke
}
