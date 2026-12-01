package api

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"tesla-remote/server/internal/auth"
	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/notify"
	"tesla-remote/server/internal/seal"
	"tesla-remote/server/internal/store"
	"tesla-remote/server/internal/tesla"
	"tesla-remote/server/internal/worker"
)

type syncDispatch struct{ w *worker.Worker }

func (d syncDispatch) Dispatch(ctx context.Context, id string) error { return d.w.Run(ctx, id) }

type recNotifier struct {
	mu   sync.Mutex
	msgs []string
}

func (n *recNotifier) count() int {
	n.mu.Lock()
	defer n.mu.Unlock()
	return len(n.msgs)
}

func (n *recNotifier) Notify(_ context.Context, subject, _ string) error {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.msgs = append(n.msgs, subject)
	return nil
}

type env struct {
	t      *testing.T
	srv    *Server
	st     *store.Memory
	car    *tesla.Fake
	alerts *recNotifier
	now    time.Time
	dev    string
	secret []byte
}

func newEnv(t *testing.T, feat string) *env {
	t.Helper()
	key := make([]byte, 32)
	_, _ = rand.Read(key)
	sl, err := seal.NewLocal(key)
	if err != nil {
		t.Fatal(err)
	}
	fs, err := features.Parse(feat)
	if err != nil {
		t.Fatal(err)
	}
	e := &env{t: t, st: store.NewMemory(), car: tesla.NewFake(), alerts: &recNotifier{}, now: time.Unix(1_800_000_000, 0)}
	e.car.WakeDelay = 0
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	w := &worker.Worker{Store: e.st, Car: e.car, Features: fs, Notifier: e.alerts, Log: log,
		WakeTimeout: time.Second, PollInterval: time.Millisecond}
	e.srv = &Server{Store: e.st, Sealer: sl, Car: e.car, Features: fs, Dispatcher: syncDispatch{w},
		Notifier: e.alerts, Log: log, Now: func() time.Time { return e.now }}
	e.st.Now = func() time.Time { return e.now }
	return e
}

var _ notify.Notifier = (*recNotifier)(nil)

func (e *env) do(req *http.Request) (int, map[string]any) {
	rec := httptest.NewRecorder()
	e.srv.ServeHTTP(rec, req)
	var out map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

func (e *env) startPairing() string {
	code, hash, err := auth.NewPairCode()
	if err != nil {
		e.t.Fatal(err)
	}
	_ = e.st.PutPairing(context.Background(), store.Pairing{CodeHash: hash, ExpiresAt: e.now.Add(auth.PairCodeTTL)})
	return code
}

func pairReq(code string) *http.Request {
	return httptest.NewRequest(http.MethodPost, "/v1/pair", strings.NewReader(`{"code":"`+code+`","name":"fr970"}`))
}

func (e *env) pair() {
	code := e.startPairing()
	status, out := e.do(pairReq(code))
	if status != http.StatusOK {
		e.t.Fatalf("pair: %d %v", status, out)
	}
	e.dev = out["id"].(string)
	e.secret, _ = base64.StdEncoding.DecodeString(out["secret"].(string))
}

func nonce() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// signedReq builds a request exactly like the watch does.
func (e *env) signedReq(method, path, payload, n string) *http.Request {
	var body io.Reader
	if method == http.MethodPost {
		b, _ := json.Marshal(map[string]string{"p": payload})
		body = bytes.NewReader(b)
	}
	req := httptest.NewRequest(method, path, body)
	ts := e.now.Unix()
	sig := auth.Sign(e.secret, auth.Canonical(method, path, ts, n, e.dev, payload))
	req.Header.Set(auth.HeaderDevice, e.dev)
	req.Header.Set(auth.HeaderTimestamp, strconv.FormatInt(ts, 10))
	req.Header.Set(auth.HeaderNonce, n)
	req.Header.Set(auth.HeaderSignature, base64.StdEncoding.EncodeToString(sig))
	return req
}

func TestPairingIsOneUseAndLocksOut(t *testing.T) {
	e := newEnv(t, "lock")
	code := e.startPairing()
	wrong := "000000"
	if code == wrong {
		wrong = "111111"
	}
	for i := 0; i < auth.PairMaxAttempts; i++ {
		if s, out := e.do(pairReq(wrong)); s != http.StatusForbidden || out["e"] != "bad_code" {
			t.Fatalf("attempt %d: %d %v", i, s, out)
		}
	}
	// 6th try, even with the RIGHT code, is refused: the code is burned.
	if s, out := e.do(pairReq(code)); s != http.StatusForbidden || out["e"] != "locked" {
		t.Fatalf("expected lockout, got %d %v", s, out)
	}
	if len(e.alerts.msgs) == 0 {
		t.Fatal("expected a lockout alert")
	}
	if s, _ := e.do(pairReq(code)); s != http.StatusForbidden {
		t.Fatal("code must stay dead")
	}

	// A fresh code works exactly once.
	code = e.startPairing()
	if s, _ := e.do(pairReq(code)); s != http.StatusOK {
		t.Fatal("fresh code should pair")
	}
	if s, _ := e.do(pairReq(code)); s != http.StatusForbidden {
		t.Fatal("code reuse must fail")
	}
}

func TestPairingExpires(t *testing.T) {
	e := newEnv(t, "lock")
	code := e.startPairing()
	e.now = e.now.Add(auth.PairCodeTTL + time.Second)
	if s, out := e.do(pairReq(code)); s != http.StatusForbidden || out["e"] != "no_pairing" {
		t.Fatalf("expired code: %d %v", s, out)
	}
}

func TestSignedRequestRules(t *testing.T) {
	e := newEnv(t, "lock")
	e.pair()

	n := nonce()
	if s, out := e.do(e.signedReq("GET", "/v1/status", "", n)); s != http.StatusOK {
		t.Fatalf("status: %d %v", s, out)
	}
	if s, _ := e.do(e.signedReq("GET", "/v1/status", "", n)); s != http.StatusUnauthorized {
		t.Fatal("replayed request must be refused")
	}

	req := e.signedReq("GET", "/v1/status", "", nonce())
	req.Header.Set(auth.HeaderSignature, base64.StdEncoding.EncodeToString(make([]byte, 32)))
	if s, _ := e.do(req); s != http.StatusUnauthorized {
		t.Fatal("bad signature must be refused")
	}

	if s, _ := e.do(httptest.NewRequest("GET", "/v1/status", nil)); s != http.StatusUnauthorized {
		t.Fatal("unsigned must be refused")
	}

	old := e.signedReq("GET", "/v1/status", "", nonce())
	e.now = e.now.Add(2 * time.Minute)
	if s, out := e.do(old); s != http.StatusUnauthorized || out["e"] != "clock" {
		t.Fatalf("stale must be refused with clock hint: %d %v", s, out)
	}

	// Signature over one command can't be used for another (payload swap).
	swap := e.signedReq("POST", "/v1/commands", "cmd=lock", nonce())
	swap.Body = io.NopCloser(strings.NewReader(`{"p":"cmd=unlock"}`))
	if s, _ := e.do(swap); s != http.StatusUnauthorized {
		t.Fatal("payload swap must be refused")
	}

	// Revoked device is refused immediately.
	_ = e.st.DeleteDevice(context.Background(), e.dev)
	if s, _ := e.do(e.signedReq("GET", "/v1/status", "", nonce())); s != http.StatusUnauthorized {
		t.Fatal("revoked device must be refused")
	}
}

func TestCommandsAllowListAndJobs(t *testing.T) {
	e := newEnv(t, "lock,climate") // unlock NOT enabled
	e.pair()

	for _, tc := range []struct {
		payload string
		code    int
		e       string
	}{
		{"cmd=unlock", http.StatusForbidden, "disabled"},
		{"cmd=sentry_on", http.StatusForbidden, "disabled"},
		{"cmd=remote_start_drive", http.StatusBadRequest, "unknown_command"},
		{"cmd=set_temp&t=99", http.StatusBadRequest, "bad_args"},
	} {
		if s, out := e.do(e.signedReq("POST", "/v1/commands", tc.payload, nonce())); s != tc.code || out["e"] != tc.e {
			t.Fatalf("%s: got %d %v", tc.payload, s, out)
		}
	}
	if len(e.car.Executed) != 0 {
		t.Fatalf("nothing should have reached the car: %v", e.car.Executed)
	}

	// Unlock the fake car directly so "lock" has something to do.
	_ = e.car.Wake(context.Background())
	_ = e.car.Execute(context.Background(), mustSpec("unlock"), features.Args{})
	e.car.Executed = nil

	s, out := e.do(e.signedReq("POST", "/v1/commands", "cmd=lock", nonce()))
	if s != http.StatusAccepted {
		t.Fatalf("lock: %d %v", s, out)
	}
	jobPath := "/v1/jobs/" + out["job"].(string)
	s, out = e.do(e.signedReq("GET", jobPath, "", nonce()))
	if s != http.StatusOK || out["s"] != store.JobDone {
		t.Fatalf("job: %d %v", s, out)
	}
	st := out["st"].(map[string]any)
	if st["lk"] != true || st["live"] != true {
		t.Fatalf("status after lock: %v", st)
	}

	// Another device can't read this job.
	jobOwner, ownerSecret := e.dev, e.secret
	e.pair()
	if s, _ := e.do(e.signedReq("GET", jobPath, "", nonce())); s != http.StatusNotFound {
		t.Fatal("other device must not see the job")
	}
	e.dev, e.secret = jobOwner, ownerSecret
}

func TestUnlockSendsAlert(t *testing.T) {
	e := newEnv(t, "lock,unlock")
	e.pair()
	e.alerts.msgs = nil
	if s, _ := e.do(e.signedReq("POST", "/v1/commands", "cmd=unlock", nonce())); s != http.StatusAccepted {
		t.Fatal("unlock should be accepted when enabled")
	}
	if len(e.alerts.msgs) != 1 || !strings.Contains(e.alerts.msgs[0], "unlock") {
		t.Fatalf("expected unlock alert, got %v", e.alerts.msgs)
	}
}

func TestRateLimit(t *testing.T) {
	e := newEnv(t, "lock")
	e.srv.CommandsPerHour = 3
	e.pair()
	for i := 0; i < 3; i++ {
		if s, _ := e.do(e.signedReq("POST", "/v1/commands", "cmd=lock", nonce())); s != http.StatusAccepted {
			t.Fatalf("command %d should pass", i)
		}
	}
	if s, out := e.do(e.signedReq("POST", "/v1/commands", "cmd=lock", nonce())); s != http.StatusTooManyRequests {
		t.Fatalf("4th should be rate limited: %d %v", s, out)
	}
}

func TestOversizedBodyRefused(t *testing.T) {
	e := newEnv(t, "lock")
	e.pair()
	big := `{"p":"` + strings.Repeat("a", 5000) + `"}`
	req := httptest.NewRequest("POST", "/v1/commands", strings.NewReader(big))
	if s, _ := e.do(req); s != http.StatusBadRequest {
		t.Fatalf("oversized body: %d", s)
	}
}

func mustSpec(name string) features.Spec {
	s, ok := features.Lookup(name)
	if !ok {
		panic(name)
	}
	return s
}

type countingSealer struct {
	seal.Sealer
	opens int
}

func (c *countingSealer) Open(ctx context.Context, purpose string, b []byte) ([]byte, error) {
	c.opens++
	return c.Sealer.Open(ctx, purpose, b)
}

func TestSecretCacheSavesKMSButRevokeStillInstant(t *testing.T) {
	e := newEnv(t, "lock")
	e.pair()
	cs := &countingSealer{Sealer: e.srv.Sealer}
	e.srv.Sealer = cs
	for i := 0; i < 5; i++ {
		if s, _ := e.do(e.signedReq("GET", "/v1/status", "", nonce())); s != http.StatusOK {
			t.Fatal("status should pass")
		}
	}
	if cs.opens != 1 {
		t.Fatalf("expected 1 KMS decrypt for 5 requests, got %d", cs.opens)
	}
	_ = e.st.DeleteDevice(context.Background(), e.dev)
	if s, _ := e.do(e.signedReq("GET", "/v1/status", "", nonce())); s != http.StatusUnauthorized {
		t.Fatal("revoked device must be refused even with a cached secret")
	}
}

func TestPublicKeyRoute(t *testing.T) {
	e := newEnv(t, "lock")
	req := httptest.NewRequest(http.MethodGet, PublicKeyPath, nil)
	if s, _ := e.do(req); s != http.StatusNotFound {
		t.Fatalf("no key configured should 404, got %d", s)
	}
	e.srv.PublicKeyPEM = []byte("-----BEGIN PUBLIC KEY-----\nabc\n-----END PUBLIC KEY-----\n")
	rec := httptest.NewRecorder()
	e.srv.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, PublicKeyPath, nil))
	if rec.Code != http.StatusOK || rec.Header().Get("Content-Type") != "application/x-pem-file" || !strings.Contains(rec.Body.String(), "PUBLIC KEY") {
		t.Fatalf("got %d %q", rec.Code, rec.Body.String())
	}
	rec = httptest.NewRecorder()
	e.srv.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, PublicKeyPath, nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("POST to key path should 404, got %d", rec.Code)
	}
}

// The VIN (needed for Bluetooth lock/unlock) goes only to a signed, paired
// watch; an unsigned request gets nothing but the refusal.
func TestStatusSendsVINOnlyToPairedWatch(t *testing.T) {
	e := newEnv(t, "lock")
	e.srv.VIN = "5YJ30123456789ABC"
	e.pair()
	s, out := e.do(e.signedReq("GET", "/v1/status", "", nonce()))
	if s != http.StatusOK || out["vin"] != "5YJ30123456789ABC" {
		t.Fatalf("status: %d %v", s, out)
	}
	rec := httptest.NewRecorder()
	e.srv.ServeHTTP(rec, httptest.NewRequest("GET", "/v1/status", nil))
	if rec.Code != http.StatusUnauthorized || strings.Contains(rec.Body.String(), "5YJ") {
		t.Fatalf("unsigned: %d %s", rec.Code, rec.Body.String())
	}
}

// Bluetooth reports only log and alert: signed, allow-listed, sane times.
func TestBluetoothEventReports(t *testing.T) {
	e := newEnv(t, "lock")
	e.pair()
	at := func(d time.Duration) string { return strconv.FormatInt(e.now.Add(d).Unix(), 10) }
	post := func(p string) (int, map[string]any) {
		return e.do(e.signedReq("POST", "/v1/events", p, nonce()))
	}

	before := e.alerts.count()
	if s, out := post("ev=unlock&at=" + at(-10*time.Minute)); s != http.StatusOK {
		t.Fatalf("unlock report: %d %v", s, out)
	}
	if e.alerts.count() != before+1 {
		t.Fatal("a Bluetooth unlock must email you")
	}
	if s, _ := post("ev=lock&at=" + at(-time.Minute)); s != http.StatusOK || e.alerts.count() != before+1 {
		t.Fatal("a Bluetooth lock is logged, not emailed")
	}
	// Sent but never confirmed by the car: you hear about it.
	if s, _ := post("ev=unlock&at=" + at(-time.Minute) + "&st=sent"); s != http.StatusOK || e.alerts.count() != before+2 {
		t.Fatal("an unconfirmed Bluetooth unlock must email you")
	}
	if s, _ := post("ev=lock&at=" + at(-time.Minute) + "&st=sent"); s != http.StatusOK || e.alerts.count() != before+3 {
		t.Fatal("an unconfirmed Bluetooth lock must email you")
	}

	for name, p := range map[string]string{
		"not on allow-list": "ev=honk&at=" + at(0),
		"in the future":     "ev=unlock&at=" + at(time.Hour),
		"too old":           "ev=unlock&at=" + at(-15*24*time.Hour),
		"no time":           "ev=unlock",
		"unknown status":    "ev=unlock&at=" + at(0) + "&st=maybe",
	} {
		if s, _ := post(p); s != http.StatusBadRequest {
			t.Errorf("%s: want 400, got %d", name, s)
		}
	}

	// Unsigned, or the body swapped under a valid signature: refused.
	req := httptest.NewRequest("POST", "/v1/events", strings.NewReader(`{"p":"ev=unlock&at=1"}`))
	if s, _ := e.do(req); s != http.StatusUnauthorized {
		t.Fatal("unsigned report must be refused")
	}
	swapped := e.signedReq("POST", "/v1/events", "ev=lock&at="+at(0), nonce())
	swapped.Body = io.NopCloser(strings.NewReader(`{"p":"ev=unlock&at=` + at(0) + `"}`))
	if s, _ := e.do(swapped); s != http.StatusUnauthorized {
		t.Fatal("a report changed after signing must be refused")
	}
	if e.car.Executed != nil {
		t.Fatal("a report must never make the car do anything")
	}
}

// The pairing emails must say whether something was BLOCKED or actually
// HAPPENED, and name the security test when it was the test. The test
// flag only changes the wording: lockout and one-use rules still apply.
func TestPairingEmailsSayWhatHappened(t *testing.T) {
	for _, test := range []bool{false, true} {
		e := newEnv(t, "lock")
		start := func() string {
			code, hash, err := auth.NewPairCode()
			if err != nil {
				t.Fatal(err)
			}
			_ = e.st.PutPairing(context.Background(), store.Pairing{CodeHash: hash, ExpiresAt: e.now.Add(auth.PairCodeTTL), Test: test})
			return code
		}
		code := start()
		wrong := "000000"
		if code == wrong {
			wrong = "111111"
		}
		for i := 0; i < auth.PairMaxAttempts; i++ {
			e.do(pairReq(wrong))
		}
		if s, out := e.do(pairReq(code)); s != http.StatusForbidden || out["e"] != "locked" {
			t.Fatalf("test=%v: lockout must still apply, got %d %v", test, s, out)
		}
		code = start()
		if s, _ := e.do(pairReq(code)); s != http.StatusOK {
			t.Fatalf("test=%v: fresh code should pair", test)
		}
		if s, _ := e.do(pairReq(code)); s != http.StatusForbidden {
			t.Fatalf("test=%v: code reuse must fail", test)
		}
		got := strings.Join(e.alerts.msgs, " | ")
		want := []string{"BLOCKED: wrong pairing codes tried", "NEW WATCH ADDED: fr970"}
		if test {
			want = []string{"security test: pairing attempt blocked", "security test: temporary watch added"}
		}
		for _, w := range want {
			if !strings.Contains(got, w) {
				t.Errorf("test=%v: emails %q missing %q", test, got, w)
			}
		}
	}

	_, msg := pairedEmail(false, "fr970", "d_123", time.Unix(0, 0))
	if !strings.Contains(msg, "revoke d_123") || !strings.Contains(msg, "can now control your car") {
		t.Errorf("new-watch email must say it can control the car and how to remove it: %q", msg)
	}
	_, msg = pairLockedEmail(false, time.Unix(0, 0))
	if !strings.Contains(msg, "nothing was paired") {
		t.Errorf("lockout email must say nothing was paired: %q", msg)
	}
}

// Debug log uploads only write to the log: signed, size- and rate-limited,
// cleaned of control characters, never an email or a car action.
func TestDebugLogUploads(t *testing.T) {
	e := newEnv(t, "lock")
	var buf bytes.Buffer
	e.pair()
	e.srv.Log = slog.New(slog.NewJSONHandler(&buf, nil))
	post := func(p string) (int, map[string]any) {
		return e.do(e.signedReq("POST", "/v1/debug", p, nonce()))
	}

	before := e.alerts.count()
	p := "== lock 14:02:33\n0.0 finding\x1b[31m red\n\n" + strings.Repeat("x", 300)
	if s, out := post(p); s != http.StatusOK || out["n"] != float64(3) {
		t.Fatalf("upload: %d %v", s, out)
	}
	var rec struct {
		Event  string   `json:"event"`
		Device string   `json:"device"`
		Lines  []string `json:"lines"`
	}
	if err := json.Unmarshal(buf.Bytes(), &rec); err != nil {
		t.Fatalf("log line: %v: %s", err, buf.String())
	}
	if rec.Event != "watch_debug" || rec.Device != e.dev || len(rec.Lines) != 3 ||
		rec.Lines[0] != "== lock 14:02:33" || rec.Lines[1] != "0.0 finding[31m red" || len(rec.Lines[2]) != MaxDebugLineLen {
		t.Fatalf("logged: %+v", rec)
	}
	if got := cleanDebug(strings.Repeat("a\n", 100)); len(got) != MaxDebugLines {
		t.Fatalf("line cap: %d", len(got))
	}

	if s, _ := post(strings.Repeat("y", MaxDebugBytes+1)); s != http.StatusBadRequest {
		t.Fatal("an oversized upload must be refused")
	}
	req := httptest.NewRequest("POST", "/v1/debug", strings.NewReader(`{"p":"hi"}`))
	if s, _ := e.do(req); s != http.StatusUnauthorized {
		t.Fatal("unsigned upload must be refused")
	}
	swapped := e.signedReq("POST", "/v1/debug", "hello", nonce())
	swapped.Body = io.NopCloser(strings.NewReader(`{"p":"other"}`))
	if s, _ := e.do(swapped); s != http.StatusUnauthorized {
		t.Fatal("an upload changed after signing must be refused")
	}
	for i := 1; i < DebugUploadsHour; i++ {
		if s, _ := post("line"); s != http.StatusOK {
			t.Fatalf("upload %d: %d", i+1, s)
		}
	}
	if s, _ := post("line"); s != http.StatusTooManyRequests {
		t.Fatalf("upload %d must be rate limited, got %d", DebugUploadsHour+1, s)
	}
	if e.alerts.count() != before || e.car.Executed != nil {
		t.Fatal("a debug upload must never email or make the car do anything")
	}
}
