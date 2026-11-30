package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/pem"
	"testing"
)

func keyPair(t *testing.T) (privPEM, pubPEM []byte) {
	t.Helper()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalECPrivateKey(k)
	pubDER, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	return pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der}),
		pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: pubDER})
}

// register must refuse a key page that doesn't serve OUR car key's public half.
func TestSameKeyGuardsTheKeyPage(t *testing.T) {
	priv, pub := keyPair(t)
	_, otherPub := keyPair(t)
	if err := sameKey(pub, priv); err != nil {
		t.Fatalf("matching key refused: %v", err)
	}
	if sameKey(otherPub, priv) == nil {
		t.Fatal("a different public key must be refused")
	}
	if sameKey(priv, priv) == nil {
		t.Fatal("a page serving a PRIVATE key must be refused")
	}
	if sameKey([]byte("<html>not found</html>"), priv) == nil {
		t.Fatal("a non-key page must be refused")
	}
}
