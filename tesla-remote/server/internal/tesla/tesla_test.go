package tesla

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"net/http"
	"net/http/httptest"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"tesla-remote/server/internal/seal"
	"tesla-remote/server/internal/store"
)

func TestTrimIsSmallAndCorrect(t *testing.T) {
	f := NewFake()
	st, err := Trim(f.data(), false)
	if err != nil {
		t.Fatal(err)
	}
	if *st.Battery != 78 || *st.RangeKm != 388 || !*st.Locked || st.Live {
		t.Fatalf("unexpected status %+v", st)
	}
	b, _ := json.Marshal(st)
	if len(b) > 400 {
		t.Fatalf("status too big for the watch: %d bytes", len(b))
	}
}

func TestTrimIgnoresMissingBlocks(t *testing.T) {
	st, err := Trim([]byte(`{"response":{"vehicle_state":{"timestamp":1800000000000,"locked":false}}}`), true)
	if err != nil {
		t.Fatal(err)
	}
	if st.Battery != nil || *st.Locked || st.At != 1_800_000_000 {
		t.Fatalf("unexpected %+v", st)
	}
}

func newManager(t *testing.T, tokenURL string, now time.Time) *TokenManager {
	t.Helper()
	k := make([]byte, 32)
	_, _ = rand.Read(k)
	sl, _ := seal.NewLocal(k)
	return &TokenManager{Store: store.NewMemory(), Sealer: sl, Now: func() time.Time { return now },
		OAuth: &OAuthClient{ClientID: "cid", TokenURL: tokenURL}}
}

func TestTokenRefreshIsSingleWriter(t *testing.T) {
	var calls atomic.Int32
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = r.ParseForm()
		if r.Form.Get("grant_type") != "refresh_token" || r.Form.Get("refresh_token") != "r1" {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":"login_required"}`))
			return
		}
		calls.Add(1)
		_, _ = w.Write([]byte(`{"access_token":"a2","refresh_token":"r2","expires_in":28800}`))
	}))
	defer ts.Close()

	now := time.Unix(1_800_000_000, 0)
	m := newManager(t, ts.URL, now)
	ctx := context.Background()
	if err := m.Save(ctx, Tokens{Access: "a1", Refresh: "r1", Expiry: now.Add(time.Minute)}, 0); err != nil {
		t.Fatal(err)
	}
	// Two concurrent managers (like two Lambda copies) sharing one store.
	m2 := &TokenManager{Store: m.Store, Sealer: m.Sealer, OAuth: m.OAuth, Now: m.Now}
	var wg sync.WaitGroup
	got := make([]string, 2)
	for i, mm := range []*TokenManager{m, m2} {
		wg.Add(1)
		go func(i int, mm *TokenManager) {
			defer wg.Done()
			a, err := mm.Access(ctx)
			if err != nil {
				t.Error(err)
			}
			got[i] = a
		}(i, mm)
	}
	wg.Wait()
	if got[0] != "a2" || got[1] != "a2" {
		t.Fatalf("both should end with the new token, got %v", got)
	}
	tok, ver, _ := m.Load(ctx)
	if tok.Refresh != "r2" || ver != 2 {
		t.Fatalf("stored %+v v%d", tok, ver)
	}
}

func TestNotLoggedIn(t *testing.T) {
	m := newManager(t, "http://127.0.0.1:1", time.Now())
	if _, err := m.Access(context.Background()); !errors.Is(err, ErrNotLoggedIn) {
		t.Fatalf("got %v", err)
	}
}

func TestParsePrivateKeyRejectsGarbage(t *testing.T) {
	if _, err := ParsePrivateKeyPEM([]byte("nope")); err == nil {
		t.Fatal("expected error")
	}
}

func TestParsePrivateKeyRoundTrip(t *testing.T) {
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	sec1, _ := x509.MarshalECPrivateKey(k)
	pkcs8, _ := x509.MarshalPKCS8PrivateKey(k)
	for name, p := range map[string][]byte{
		"sec1":  pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: sec1}),
		"pkcs8": pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: pkcs8}),
	} {
		got, err := ParsePrivateKeyPEM(p)
		if err != nil || got == nil {
			t.Fatalf("%s: %v", name, err)
		}
		pub := got.PublicBytes()
		want, _ := k.PublicKey.Bytes()
		if string(pub) != string(want) {
			t.Fatalf("%s: public key mismatch", name)
		}
	}
	// A P-384 key must be refused: Tesla only supports P-256.
	k384, _ := ecdsa.GenerateKey(elliptic.P384(), rand.Reader)
	der, _ := x509.MarshalECPrivateKey(k384)
	if _, err := ParsePrivateKeyPEM(pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der})); err == nil {
		t.Fatal("P-384 must be rejected")
	}
}

func TestValidatePublicKeyPEM(t *testing.T) {
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	pub, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	good := pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: pub})
	if err := ValidatePublicKeyPEM(good); err != nil {
		t.Fatalf("good key rejected: %v", err)
	}
	priv, _ := x509.MarshalECPrivateKey(k)
	if err := ValidatePublicKeyPEM(pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: priv})); err == nil {
		t.Fatal("private key must be refused")
	}
	if err := ValidatePublicKeyPEM(append(good, good...)); err == nil {
		t.Fatal("two blocks must be refused (could hide extra content)")
	}
	k384, _ := ecdsa.GenerateKey(elliptic.P384(), rand.Reader)
	pub384, _ := x509.MarshalPKIXPublicKey(&k384.PublicKey)
	if err := ValidatePublicKeyPEM(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: pub384})); err == nil {
		t.Fatal("P-384 must be refused")
	}
}
