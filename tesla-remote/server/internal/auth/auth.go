// Package auth checks that a request really came from a paired watch.
//
// The watch signs every request with a secret it got once, at pairing time:
//
//	signature = base64( HMAC-SHA256( secret, canonical ) )
//	canonical = "TR1\n" + METHOD + "\n" + PATH + "\n" + TIMESTAMP + "\n" +
//	            NONCE + "\n" + DEVICE_ID + "\n" + hex(SHA256(payload))
//
// The server refuses a request that is unsigned, signed wrongly, too old or
// too new (clock window), or that reuses a nonce (replay).
package auth

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"regexp"
	"strconv"
	"time"
)

// Header names sent by the watch.
const (
	HeaderDevice    = "X-Device-Id"
	HeaderTimestamp = "X-Timestamp"
	HeaderNonce     = "X-Nonce"
	HeaderSignature = "X-Signature"
)

// MaxSkew is how far the watch clock may be from the server clock.
const MaxSkew = 60 * time.Second

// SecretSize is the length of a device secret in bytes.
const SecretSize = 32

// Reasons a request is rejected. They are logged (never sent in detail to the
// client) and feed a CloudWatch alarm.
var (
	ErrMissing   = errors.New("missing auth headers")
	ErrMalformed = errors.New("malformed auth headers")
	ErrStale     = errors.New("timestamp outside allowed window")
	ErrBadSig    = errors.New("bad signature")
	ErrReplay    = errors.New("nonce already used")
	ErrNoDevice  = errors.New("unknown or revoked device")
)

var (
	nonceRe  = regexp.MustCompile(`^[0-9a-f]{32}$`)
	deviceRe = regexp.MustCompile(`^d_[0-9a-f]{16}$`)
)

// Signed holds the auth parts of one request.
type Signed struct {
	DeviceID  string
	Timestamp int64
	Nonce     string
	Signature []byte
}

// Parse reads and sanity-checks the auth headers.
func Parse(get func(string) string) (Signed, error) {
	dev, ts, nonce, sig := get(HeaderDevice), get(HeaderTimestamp), get(HeaderNonce), get(HeaderSignature)
	if dev == "" || ts == "" || nonce == "" || sig == "" {
		return Signed{}, ErrMissing
	}
	if !deviceRe.MatchString(dev) || !nonceRe.MatchString(nonce) || len(sig) > 64 {
		return Signed{}, ErrMalformed
	}
	t, err := strconv.ParseInt(ts, 10, 64)
	if err != nil {
		return Signed{}, ErrMalformed
	}
	raw, err := base64.StdEncoding.DecodeString(sig)
	if err != nil { // tolerate unpadded base64 from the watch
		raw, err = base64.RawStdEncoding.DecodeString(sig)
	}
	if err != nil || len(raw) != sha256.Size {
		return Signed{}, ErrMalformed
	}
	return Signed{DeviceID: dev, Timestamp: t, Nonce: nonce, Signature: raw}, nil
}

// Canonical builds the exact string that is signed.
func Canonical(method, path string, ts int64, nonce, deviceID, payload string) string {
	sum := sha256.Sum256([]byte(payload))
	return "TR1\n" + method + "\n" + path + "\n" + strconv.FormatInt(ts, 10) + "\n" +
		nonce + "\n" + deviceID + "\n" + hex.EncodeToString(sum[:])
}

// Sign computes a signature (used by tests and the admin tool's self-test).
func Sign(secret []byte, canonical string) []byte {
	m := hmac.New(sha256.New, secret)
	m.Write([]byte(canonical))
	return m.Sum(nil)
}

// CheckTime rejects timestamps outside the allowed window.
func CheckTime(ts int64, now time.Time) error {
	d := now.Sub(time.Unix(ts, 0))
	if d > MaxSkew || d < -MaxSkew {
		return ErrStale
	}
	return nil
}

// Verify checks the signature in constant time.
func Verify(secret []byte, s Signed, method, path, payload string) error {
	want := Sign(secret, Canonical(method, path, s.Timestamp, s.Nonce, s.DeviceID, payload))
	if !hmac.Equal(want, s.Signature) {
		return ErrBadSig
	}
	return nil
}
