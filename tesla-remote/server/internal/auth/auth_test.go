package auth

import (
	"encoding/base64"
	"errors"
	"strconv"
	"testing"
	"time"
)

const (
	testDev   = "d_0123456789abcdef"
	testNonce = "00112233445566778899aabbccddeeff"
)

func headers(sig []byte, ts int64) map[string]string {
	return map[string]string{
		HeaderDevice:    testDev,
		HeaderTimestamp: strconv.FormatInt(ts, 10),
		HeaderNonce:     testNonce,
		HeaderSignature: base64.StdEncoding.EncodeToString(sig),
	}
}

func TestVerify(t *testing.T) {
	secret := []byte("0123456789abcdef0123456789abcdef")
	now := time.Unix(1_800_000_000, 0)
	good := Sign(secret, Canonical("POST", "/v1/commands", now.Unix(), testNonce, testDev, "cmd=lock"))

	tests := []struct {
		name    string
		hdr     map[string]string
		method  string
		path    string
		payload string
		secret  []byte
		at      time.Time
		want    error
	}{
		{"valid", headers(good, now.Unix()), "POST", "/v1/commands", "cmd=lock", secret, now, nil},
		{"payload changed", headers(good, now.Unix()), "POST", "/v1/commands", "cmd=unlock", secret, now, ErrBadSig},
		{"path changed", headers(good, now.Unix()), "POST", "/v1/status", "cmd=lock", secret, now, ErrBadSig},
		{"method changed", headers(good, now.Unix()), "GET", "/v1/commands", "cmd=lock", secret, now, ErrBadSig},
		{"wrong secret", headers(good, now.Unix()), "POST", "/v1/commands", "cmd=lock", []byte("x"), now, ErrBadSig},
		{"too old", headers(good, now.Unix()), "POST", "/v1/commands", "cmd=lock", secret, now.Add(2 * time.Minute), ErrStale},
		{"from future", headers(good, now.Unix()), "POST", "/v1/commands", "cmd=lock", secret, now.Add(-2 * time.Minute), ErrStale},
		{"missing", map[string]string{}, "POST", "/v1/commands", "", secret, now, ErrMissing},
		{"bad nonce", map[string]string{HeaderDevice: testDev, HeaderTimestamp: "1", HeaderNonce: "zz", HeaderSignature: "AA=="}, "POST", "/", "", secret, now, ErrMalformed},
		{"bad device", map[string]string{HeaderDevice: "admin", HeaderTimestamp: "1", HeaderNonce: testNonce, HeaderSignature: "AA=="}, "POST", "/", "", secret, now, ErrMalformed},
		{"short sig", map[string]string{HeaderDevice: testDev, HeaderTimestamp: "1", HeaderNonce: testNonce, HeaderSignature: "AA=="}, "POST", "/", "", secret, now, ErrMalformed},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			s, err := Parse(func(k string) string { return tc.hdr[k] })
			if err == nil {
				err = CheckTime(s.Timestamp, tc.at)
			}
			if err == nil {
				err = Verify(tc.secret, s, tc.method, tc.path, tc.payload)
			}
			if !errors.Is(err, tc.want) {
				t.Fatalf("got %v, want %v", err, tc.want)
			}
		})
	}
}

func TestPairCode(t *testing.T) {
	code, hash, err := NewPairCode()
	if err != nil {
		t.Fatal(err)
	}
	if !ValidPairCodeFormat(code) {
		t.Fatalf("bad format %q", code)
	}
	if !PairCodeMatches(code, hash) {
		t.Fatal("code should match its hash")
	}
	if PairCodeMatches("000000", hash) && code != "000000" {
		t.Fatal("other code should not match")
	}
	for _, bad := range []string{"", "12345", "1234567", "abcdef", "12345a"} {
		if ValidPairCodeFormat(bad) {
			t.Fatalf("%q should be invalid", bad)
		}
	}
}

func TestNewDeviceIDFormat(t *testing.T) {
	id, err := NewDeviceID()
	if err != nil {
		t.Fatal(err)
	}
	if !deviceRe.MatchString(id) {
		t.Fatalf("bad id %q", id)
	}
}
