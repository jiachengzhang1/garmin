// Package store keeps the server's small amount of state: paired devices, the
// pending pairing code, used nonces, rate-limit counters, command jobs, Tesla
// tokens (sealed) and the last known car status.
package store

import (
	"context"
	"errors"
	"time"
)

// ErrConflict means a conditional write lost a race.
var ErrConflict = errors.New("conflict")

// ErrNotFound means the item didn't exist (e.g. revoking a mistyped device id).
var ErrNotFound = errors.New("not found")

// ErrLocked means pairing was locked after too many wrong codes.
var ErrLocked = errors.New("pairing locked")

// Device is a paired watch.
type Device struct {
	ID           string    `dynamodbav:"id"`
	Name         string    `dynamodbav:"name"`
	SealedSecret []byte    `dynamodbav:"secret"`
	CreatedAt    time.Time `dynamodbav:"created"`
}

// Pairing is the one pending pairing code (only its hash).
type Pairing struct {
	CodeHash  string    `dynamodbav:"hash"`
	ExpiresAt time.Time `dynamodbav:"exp"`
	Attempts  int       `dynamodbav:"attempts"`
	// Test marks a code made by the attack test (`make security`), so its
	// alert emails say so. Only someone with AWS access can set it; it
	// changes the email wording and nothing else.
	Test bool `dynamodbav:"test,omitempty"`
}

// Job states, in order.
const (
	JobQueued  = "queued"
	JobWaking  = "waking"
	JobSending = "sending"
	JobDone    = "done"
	JobFailed  = "failed"
)

// Job is one command being carried out in the background.
type Job struct {
	ID        string    `dynamodbav:"id"`
	DeviceID  string    `dynamodbav:"device"`
	Command   string    `dynamodbav:"cmd"`
	Payload   string    `dynamodbav:"payload"`
	State     string    `dynamodbav:"state"`
	Error     string    `dynamodbav:"err,omitempty"`
	Status    []byte    `dynamodbav:"status,omitempty"` // trimmed status JSON after the command
	CreatedAt time.Time `dynamodbav:"created"`
	UpdatedAt time.Time `dynamodbav:"updated"`
}

// SealedTokens is the encrypted Tesla token set plus a version for safe swaps.
type SealedTokens struct {
	Sealed  []byte `dynamodbav:"sealed"`
	Version int    `dynamodbav:"ver"`
}

// Store is implemented by DynamoDB (AWS) and Memory (tests, local dev).
type Store interface {
	PutDevice(ctx context.Context, d Device) error
	GetDevice(ctx context.Context, id string) (*Device, error) // nil, nil if absent
	ListDevices(ctx context.Context) ([]Device, error)
	// DeleteDevice returns ErrNotFound if there was no such device.
	DeleteDevice(ctx context.Context, id string) error

	PutPairing(ctx context.Context, p Pairing) error
	GetPairing(ctx context.Context) (*Pairing, error)
	// AddPairingAttempt atomically counts one attempt. It returns ErrLocked
	// when the limit is reached (and the pairing is then deleted).
	AddPairingAttempt(ctx context.Context, max int) error
	// ConsumePairing deletes the pairing only if it still exists, so a code
	// can be used once even if two requests race. Returns ErrConflict if gone.
	ConsumePairing(ctx context.Context) error

	// UseNonce records a nonce. Returns false if it was already used.
	UseNonce(ctx context.Context, deviceID, nonce string, keepUntil time.Time) (bool, error)
	// Incr increments a counter that expires at keepUntil and returns the new value.
	Incr(ctx context.Context, key string, keepUntil time.Time) (int, error)

	PutJob(ctx context.Context, j Job) error
	GetJob(ctx context.Context, id string) (*Job, error)
	// ClaimJob moves a job from "queued" to "waking" only if it is still
	// queued, so a duplicated background event can't run a command twice.
	ClaimJob(ctx context.Context, id string, at time.Time) error

	// AcquireLease takes a short named lock across all Lambda copies
	// (used so only one refreshes the single-use Tesla token). False if held.
	AcquireLease(ctx context.Context, name string, until time.Time) (bool, error)

	GetTokens(ctx context.Context) (*SealedTokens, error)
	// PutTokens writes only if the stored version equals expectVersion
	// (0 = none stored yet). Returns ErrConflict otherwise.
	PutTokens(ctx context.Context, sealed []byte, expectVersion int) error

	// Blobs: last car status, Tesla session cache.
	GetBlob(ctx context.Context, key string) ([]byte, error)
	PutBlob(ctx context.Context, key string, b []byte) error
}

// Blob keys.
const (
	BlobStatus        = "status"
	BlobStatusChecked = "status_checked" // when we last asked Tesla (RFC3339)
	BlobSessions      = "sessions"
)

// JobTTL is how long finished jobs are kept.
const JobTTL = 24 * time.Hour
