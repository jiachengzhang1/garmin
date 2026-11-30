package auth

import (
	"encoding/base64"
	"testing"
)

// TestSharedVector pins the exact bytes the watch must produce. The same
// values are checked by watch/test/SignerTest.mc, so the two sides can't drift.
func TestSharedVector(t *testing.T) {
	secret := []byte("0123456789abcdef0123456789abcdef")
	c := Canonical("POST", "/v1/commands", 1800000000, "00112233445566778899aabbccddeeff", "d_0123456789abcdef", "cmd=lock")
	wantCanon := "TR1\nPOST\n/v1/commands\n1800000000\n00112233445566778899aabbccddeeff\nd_0123456789abcdef\n" +
		"13814019e3e9a435a6468c847925b744918d21ec454188d7c53bff733667c15e"
	sig := base64.StdEncoding.EncodeToString(Sign(secret, c))
	t.Logf("canonical=%q sig=%s", c, sig)
	if c != wantCanon {
		t.Fatalf("canonical changed:\n%q", c)
	}
	if sig != "JnJA6sjjYEFGOpqfP6SdQFMXDsaX0g8mvQ4m8HLiGBY=" {
		t.Fatalf("signature changed: %s", sig)
	}
}
