package auth

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"math/big"
	"regexp"
	"time"
)

// Pairing rules.
const (
	PairCodeTTL      = 10 * time.Minute
	PairMaxAttempts  = 5
	pairCodeDigits   = 6
	pairCodeMaxValue = 1_000_000
)

var pairCodeRe = regexp.MustCompile(`^[0-9]{6}$`)

// NewPairCode returns a random 6-digit code and its hash. Only the hash is stored.
func NewPairCode() (code string, hash string, err error) {
	n, err := rand.Int(rand.Reader, big.NewInt(pairCodeMaxValue))
	if err != nil {
		return "", "", err
	}
	code = fmt.Sprintf("%0*d", pairCodeDigits, n.Int64())
	return code, HashPairCode(code), nil
}

// HashPairCode hashes a code for storage/comparison.
func HashPairCode(code string) string {
	sum := sha256.Sum256([]byte("tesla-remote-pair:" + code))
	return hex.EncodeToString(sum[:])
}

// ValidPairCodeFormat checks the code looks like 6 digits.
func ValidPairCodeFormat(code string) bool { return pairCodeRe.MatchString(code) }

// PairCodeMatches compares in constant time.
func PairCodeMatches(code, storedHash string) bool {
	got := HashPairCode(code)
	return subtle.ConstantTimeCompare([]byte(got), []byte(storedHash)) == 1
}

// NewDeviceID returns an id like d_0123456789abcdef.
func NewDeviceID() (string, error) {
	b := make([]byte, 8)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return "d_" + hex.EncodeToString(b), nil
}

// NewSecret returns a fresh random device secret.
func NewSecret() ([]byte, error) {
	b := make([]byte, SecretSize)
	_, err := rand.Read(b)
	return b, err
}
