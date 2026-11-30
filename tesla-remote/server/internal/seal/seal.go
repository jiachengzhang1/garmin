// Package seal encrypts small secrets (device secrets, Tesla tokens) before
// they are stored. In AWS it uses KMS; locally it uses AES-GCM with a key from
// the environment so tests and the simulator work without AWS.
package seal

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"errors"
	"fmt"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/kms"
)

// Sealer encrypts and decrypts small blobs. purpose is bound into the
// ciphertext so a sealed device secret can't be swapped in as a token, etc.
type Sealer interface {
	Seal(ctx context.Context, purpose string, plain []byte) ([]byte, error)
	Open(ctx context.Context, purpose string, sealed []byte) ([]byte, error)
}

// KMS seals with an AWS KMS key.
type KMS struct {
	Client *kms.Client
	KeyID  string
}

func encCtx(purpose string) map[string]string {
	return map[string]string{"app": "tesla-remote", "purpose": purpose}
}

// Seal implements Sealer.
func (k KMS) Seal(ctx context.Context, purpose string, plain []byte) ([]byte, error) {
	out, err := k.Client.Encrypt(ctx, &kms.EncryptInput{
		KeyId:             aws.String(k.KeyID),
		Plaintext:         plain,
		EncryptionContext: encCtx(purpose),
	})
	if err != nil {
		return nil, fmt.Errorf("kms encrypt: %w", err)
	}
	return out.CiphertextBlob, nil
}

// Open implements Sealer.
func (k KMS) Open(ctx context.Context, purpose string, sealed []byte) ([]byte, error) {
	out, err := k.Client.Decrypt(ctx, &kms.DecryptInput{
		KeyId:             aws.String(k.KeyID),
		CiphertextBlob:    sealed,
		EncryptionContext: encCtx(purpose),
	})
	if err != nil {
		return nil, fmt.Errorf("kms decrypt: %w", err)
	}
	return out.Plaintext, nil
}

// Local seals with AES-256-GCM. For local development and tests only.
type Local struct{ aead cipher.AEAD }

// NewLocal makes a Local sealer from a 32-byte key.
func NewLocal(key []byte) (*Local, error) {
	if len(key) != 32 {
		return nil, errors.New("local seal key must be 32 bytes")
	}
	b, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	g, err := cipher.NewGCM(b)
	if err != nil {
		return nil, err
	}
	return &Local{aead: g}, nil
}

// Seal implements Sealer.
func (l *Local) Seal(_ context.Context, purpose string, plain []byte) ([]byte, error) {
	nonce := make([]byte, l.aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}
	return l.aead.Seal(nonce, nonce, plain, []byte(purpose)), nil
}

// Open implements Sealer.
func (l *Local) Open(_ context.Context, purpose string, sealed []byte) ([]byte, error) {
	n := l.aead.NonceSize()
	if len(sealed) < n {
		return nil, errors.New("sealed data too short")
	}
	return l.aead.Open(nil, sealed[:n], sealed[n:], []byte(purpose))
}
