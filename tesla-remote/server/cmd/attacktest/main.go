// Command attacktest attacks YOUR live server the way an intruder would and
// checks that every attempt is refused. It is part of the security review
// (SECURITY.md, step d) and should be re-run after any server change.
//
//	eval "$(terraform -chdir=../infra output -raw admin_env)"
//	go run ./cmd/attacktest -url https://api.car.example.com
//
// It creates a temporary paired device, uses it, and revokes it at the end.
// It never sends a command that reaches the car (only refused ones), so it
// doesn't wake the car or cost Tesla API credit.
package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"tesla-remote/server/internal/app"
	"tesla-remote/server/internal/auth"
	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/store"
)

type tester struct {
	base   string
	hc     *http.Client
	failed int
	warned int
	dev    string
	secret []byte
}

func main() {
	url := flag.String("url", os.Getenv("API_URL"), "API base URL, e.g. https://api.car.example.com")
	flag.Parse()
	os.Exit(runMain(*url))
}

func runMain(url string) int {
	if url == "" {
		fmt.Fprintln(os.Stderr, "set -url or API_URL")
		return 2
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	d, err := app.Build(ctx)
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		return 2
	}
	t := &tester{base: strings.TrimRight(url, "/"), hc: &http.Client{Timeout: 15 * time.Second}}
	t.run(ctx, d)
	if t.failed > 0 {
		fmt.Printf("\n%d check(s) FAILED. Do not enable unlock until fixed.\n", t.failed)
		return 1
	}
	if t.warned > 0 {
		fmt.Printf("\nAll attacks were refused. ✔ (%d warning(s): extra protection that didn't trigger this time; see above)\n", t.warned)
		return 0
	}
	fmt.Println("\nAll attacks were refused. ✔")
	return 0
}

// warn reports extra protection that AWS doesn't guarantee. It never fails
// the run: the hard check for the same attack is next to it.
func (t *tester) warn(name string, ok bool, detail string) {
	if ok {
		fmt.Printf("[PASS] %s %s\n", name, detail)
		return
	}
	t.warned++
	fmt.Printf("[WARN] %s %s\n", name, detail)
}

func (t *tester) check(name string, ok bool, detail string) {
	mark := "PASS"
	if !ok {
		mark = "FAIL"
		t.failed++
	}
	fmt.Printf("[%s] %s %s\n", mark, name, detail)
}

func (t *tester) send(ctx context.Context, method, path string, body []byte, hdr map[string]string) (int, string) {
	req, err := http.NewRequestWithContext(ctx, method, t.base+path, bytes.NewReader(body))
	if err != nil {
		return 0, err.Error()
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	res, err := t.hc.Do(req)
	if err != nil {
		return 0, err.Error()
	}
	defer func() { _ = res.Body.Close() }()
	b, _ := io.ReadAll(io.LimitReader(res.Body, 2048))
	return res.StatusCode, strings.TrimSpace(string(b))
}

func nonce() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (t *tester) signed(ts int64, n, method, path, payload string) map[string]string {
	sig := auth.Sign(t.secret, auth.Canonical(method, path, ts, n, t.dev, payload))
	return map[string]string{
		auth.HeaderDevice: t.dev, auth.HeaderTimestamp: strconv.FormatInt(ts, 10),
		auth.HeaderNonce: n, auth.HeaderSignature: base64.StdEncoding.EncodeToString(sig),
	}
}

func cmdBody(p string) []byte {
	b, _ := json.Marshal(map[string]string{"p": p})
	return b
}

func (t *tester) newPairing(ctx context.Context, d *app.Deps) string {
	code, hash, _ := auth.NewPairCode()
	// Test: true makes the alert emails say "security test".
	if err := d.Store.PutPairing(ctx, store.Pairing{CodeHash: hash, ExpiresAt: time.Now().Add(auth.PairCodeTTL), Test: true}); err != nil {
		t.check("create pairing code", false, err.Error())
	}
	return code
}

func (t *tester) run(ctx context.Context, d *app.Deps) {
	fmt.Println("Attacking", t.base, "...")

	// 1. Strangers without a signature.
	s, _ := t.send(ctx, "GET", "/v1/status", nil, nil)
	t.check("no signature", s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "GET", "/v1/status", nil, map[string]string{
		auth.HeaderDevice: "d_0000000000000000", auth.HeaderTimestamp: strconv.FormatInt(time.Now().Unix(), 10),
		auth.HeaderNonce: nonce(), auth.HeaderSignature: base64.StdEncoding.EncodeToString(make([]byte, 32)),
	})
	t.check("made-up device + fake signature", s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "GET", "/v1/admin", nil, nil)
	t.check("unknown route", s == http.StatusNotFound, fmt.Sprint(s))
	s, _ = t.send(ctx, "GET", "/", nil, nil)
	t.check("root path", s == http.StatusNotFound, fmt.Sprint(s))
	s, body := t.send(ctx, "GET", "/.well-known/appspecific/com.tesla.3p.public-key.pem", nil, nil)
	t.check("public key served, and it is ONLY a public key", s == http.StatusOK && strings.Contains(body, "BEGIN PUBLIC KEY") && !strings.Contains(body, "PRIVATE"), fmt.Sprint(s))

	// 2. Guessing the pairing code: lockout after 5 tries.
	code := t.newPairing(ctx, d)
	wrong := "000000"
	if code == wrong {
		wrong = "111111"
	}
	lockedOut := false
	for i := 0; i < auth.PairMaxAttempts+1; i++ {
		time.Sleep(5500 * time.Millisecond) // stay under the edge throttle so we test the app's lockout
		s, body := t.send(ctx, "POST", "/v1/pair", []byte(`{"code":"`+wrong+`"}`), nil)
		if strings.Contains(body, "locked") {
			lockedOut = true
		}
		_ = s
	}
	time.Sleep(5500 * time.Millisecond)
	s, _ = t.send(ctx, "POST", "/v1/pair", []byte(`{"code":"`+code+`"}`), nil)
	t.check("pairing locks after 5 wrong codes (right code refused after)", lockedOut && s == http.StatusForbidden, fmt.Sprint(s))

	// 3. A pairing flood. HARD check: the server refuses every request.
	// The edge throttle (API Gateway, 1 per 5 s on this route) is extra: AWS
	// applies it only approximately, and 13 requests in ~1 s have got
	// through it (2026-12-01), so it is a warning, not a failure.
	throttled, allRefused, through := false, true, 0
	for i := 0; i < 12; i++ {
		s, _ := t.send(ctx, "POST", "/v1/pair", []byte(`{"code":"123456"}`), nil)
		switch s {
		case http.StatusTooManyRequests:
			throttled = true
		case http.StatusForbidden:
			through++
		default:
			allRefused = false
		}
	}
	t.check("pairing flood: every request refused", allRefused, "")
	t.warn("pairing flood: edge throttle triggered", throttled, fmt.Sprintf("(%d of 12 reached the server, which refused them)", through))

	// 4. Pair a temporary device the honest way.
	time.Sleep(6 * time.Second)
	code = t.newPairing(ctx, d)
	s, body = t.send(ctx, "POST", "/v1/pair", []byte(`{"code":"`+code+`","name":"attacktest"}`), nil)
	var pr struct{ ID, Secret string }
	_ = json.Unmarshal([]byte(body), &pr)
	t.dev = pr.ID
	t.secret, _ = base64.StdEncoding.DecodeString(pr.Secret)
	if s != http.StatusOK || t.dev == "" {
		t.check("pair temporary device", false, fmt.Sprint(s, " ", body))
		return
	}
	defer func() {
		_ = d.Store.DeleteDevice(context.Background(), t.dev)
		fmt.Println("(temporary device", t.dev, "removed)")
	}()
	s, _ = t.send(ctx, "POST", "/v1/pair", []byte(`{"code":"`+code+`"}`), nil)
	t.check("pairing code works only once", s == http.StatusForbidden || s == http.StatusTooManyRequests, fmt.Sprint(s))

	// 5. Signed requests: replay, stale, tampering.
	now := time.Now().Unix()
	n := nonce()
	h := t.signed(now, n, "GET", "/v1/status", "")
	s, _ = t.send(ctx, "GET", "/v1/status", nil, h)
	t.check("valid signed request accepted", s == http.StatusOK, fmt.Sprint(s))
	s, _ = t.send(ctx, "GET", "/v1/status", nil, h)
	t.check("replayed request refused", s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "GET", "/v1/status", nil, t.signed(now-180, nonce(), "GET", "/v1/status", ""))
	t.check("3-minute-old request refused", s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "GET", "/v1/status", nil, t.signed(now+180, nonce(), "GET", "/v1/status", ""))
	t.check("future-dated request refused", s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "POST", "/v1/commands", cmdBody("cmd=unlock"), t.signed(now, nonce(), "POST", "/v1/commands", "cmd=lock"))
	t.check("signature for 'lock' can't be reused for 'unlock'", s == http.StatusUnauthorized, fmt.Sprint(s))

	// 6. Allow-list: never reach the car.
	s, _ = t.send(ctx, "POST", "/v1/commands", cmdBody("cmd=remote_start_drive"), t.signed(now, nonce(), "POST", "/v1/commands", "cmd=remote_start_drive"))
	t.check("unknown command refused", s == http.StatusBadRequest, fmt.Sprint(s))
	for _, g := range features.AllGroups {
		if d.Config.Features[g] {
			continue
		}
		for _, name := range features.Names() {
			if spec, _ := features.Lookup(name); spec.Group == g {
				p := "cmd=" + name
				s, _ = t.send(ctx, "POST", "/v1/commands", cmdBody(p), t.signed(now, nonce(), "POST", "/v1/commands", p))
				t.check("disabled command "+name+" refused", s == http.StatusForbidden, fmt.Sprint(s))
				break
			}
		}
	}
	p := "cmd=set_temp&t=99"
	s, _ = t.send(ctx, "POST", "/v1/commands", cmdBody(p), t.signed(now, nonce(), "POST", "/v1/commands", p))
	t.check("out-of-range argument refused", s == http.StatusBadRequest, fmt.Sprint(s))
	big := cmdBody(strings.Repeat("a", 6000))
	s, _ = t.send(ctx, "POST", "/v1/commands", big, nil)
	t.check("oversized body refused", s == http.StatusBadRequest || s == http.StatusRequestEntityTooLarge || s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "POST", "/v1/commands", []byte("{not json"), nil)
	t.check("garbled body refused", s == http.StatusBadRequest, fmt.Sprint(s))
	s, _ = t.send(ctx, "GET", "/v1/jobs/00000000000000000000000000000000", nil, t.signed(now, nonce(), "GET", "/v1/jobs/00000000000000000000000000000000", ""))
	t.check("someone else's / missing job hidden", s == http.StatusNotFound, fmt.Sprint(s))

	// Bluetooth reports (POST /v1/events) only log/alert, but must still be locked down.
	ev := "ev=lock&at=" + fmt.Sprint(now)
	s, _ = t.send(ctx, "POST", "/v1/events", cmdBody(ev), nil)
	t.check("unsigned Bluetooth report refused", s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "POST", "/v1/events", cmdBody("ev=honk&at="+fmt.Sprint(now)), t.signed(now, nonce(), "POST", "/v1/events", "ev=honk&at="+fmt.Sprint(now)))
	t.check("Bluetooth report not on allow-list refused", s == http.StatusBadRequest, fmt.Sprint(s))
	s, _ = t.send(ctx, "POST", "/v1/events", cmdBody("ev=unlock&at="+fmt.Sprint(now)), t.signed(now, nonce(), "POST", "/v1/events", ev))
	t.check("Bluetooth report changed after signing refused", s == http.StatusUnauthorized, fmt.Sprint(s))

	// Debug log uploads (POST /v1/debug) only write to the log; still signed.
	s, _ = t.send(ctx, "POST", "/v1/debug", cmdBody("attack test line"), nil)
	t.check("unsigned debug upload refused", s == http.StatusUnauthorized, fmt.Sprint(s))
	s, _ = t.send(ctx, "POST", "/v1/debug", cmdBody("other"), t.signed(now, nonce(), "POST", "/v1/debug", "attack test line"))
	t.check("debug upload changed after signing refused", s == http.StatusUnauthorized, fmt.Sprint(s))

	// 7. Revoke works instantly. Pause first: the requests above can use up
	// the edge throttle's burst, and a 429 there would hide the answer.
	_ = d.Store.DeleteDevice(ctx, t.dev)
	time.Sleep(4 * time.Second)
	s, _ = t.send(ctx, "GET", "/v1/status", nil, t.signed(time.Now().Unix(), nonce(), "GET", "/v1/status", ""))
	t.check("revoked watch refused immediately", s == http.StatusUnauthorized, fmt.Sprint(s))

	fmt.Println("\nCheck your email: you should have alerts for the pairing lockout, the new pairing, and the refused commands.")
}
