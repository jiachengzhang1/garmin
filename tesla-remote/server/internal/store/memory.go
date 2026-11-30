package store

import (
	"context"
	"sort"
	"sync"
	"time"
)

// Memory is an in-memory Store for tests and local development.
type Memory struct {
	mu       sync.Mutex
	devices  map[string]Device
	pairing  *Pairing
	nonces   map[string]time.Time
	counters map[string]int
	jobs     map[string]Job
	tokens   *SealedTokens
	blobs    map[string][]byte
	leases   map[string]time.Time
	Now      func() time.Time
}

// NewMemory returns an empty Memory store.
func NewMemory() *Memory {
	return &Memory{
		devices: map[string]Device{}, nonces: map[string]time.Time{},
		counters: map[string]int{}, jobs: map[string]Job{}, blobs: map[string][]byte{}, leases: map[string]time.Time{},
		Now: time.Now,
	}
}

// PutDevice implements Store.
func (m *Memory) PutDevice(_ context.Context, d Device) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.devices[d.ID] = d
	return nil
}

// GetDevice implements Store.
func (m *Memory) GetDevice(_ context.Context, id string) (*Device, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	d, ok := m.devices[id]
	if !ok {
		return nil, nil
	}
	return &d, nil
}

// ListDevices implements Store.
func (m *Memory) ListDevices(_ context.Context) ([]Device, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Device, 0, len(m.devices))
	for _, d := range m.devices {
		out = append(out, d)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out, nil
}

// DeleteDevice implements Store.
func (m *Memory) DeleteDevice(_ context.Context, id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.devices[id]; !ok {
		return ErrNotFound
	}
	delete(m.devices, id)
	return nil
}

// PutPairing implements Store.
func (m *Memory) PutPairing(_ context.Context, p Pairing) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.pairing = &p
	return nil
}

// GetPairing implements Store.
func (m *Memory) GetPairing(_ context.Context) (*Pairing, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.pairing == nil {
		return nil, nil
	}
	p := *m.pairing
	return &p, nil
}

// AddPairingAttempt implements Store.
func (m *Memory) AddPairingAttempt(_ context.Context, max int) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.pairing == nil {
		return ErrConflict
	}
	if m.pairing.Attempts >= max {
		m.pairing = nil
		return ErrLocked
	}
	m.pairing.Attempts++
	return nil
}

// ConsumePairing implements Store.
func (m *Memory) ConsumePairing(_ context.Context) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.pairing == nil {
		return ErrConflict
	}
	m.pairing = nil
	return nil
}

// UseNonce implements Store.
func (m *Memory) UseNonce(_ context.Context, deviceID, nonce string, keepUntil time.Time) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := deviceID + "#" + nonce
	if exp, ok := m.nonces[k]; ok && exp.After(m.Now()) {
		return false, nil
	}
	m.nonces[k] = keepUntil
	return true, nil
}

// Incr implements Store. (Expiry is ignored; keys are time-bucketed by callers.)
func (m *Memory) Incr(_ context.Context, key string, _ time.Time) (int, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.counters[key]++
	return m.counters[key], nil
}

// PutJob implements Store.
func (m *Memory) PutJob(_ context.Context, j Job) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.jobs[j.ID] = j
	return nil
}

// GetJob implements Store.
func (m *Memory) GetJob(_ context.Context, id string) (*Job, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	j, ok := m.jobs[id]
	if !ok {
		return nil, nil
	}
	return &j, nil
}

// ClaimJob implements Store.
func (m *Memory) ClaimJob(_ context.Context, id string, at time.Time) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	j, ok := m.jobs[id]
	if !ok || j.State != JobQueued {
		return ErrConflict
	}
	j.State, j.UpdatedAt = JobWaking, at
	m.jobs[id] = j
	return nil
}

// AcquireLease implements Store.
func (m *Memory) AcquireLease(_ context.Context, name string, until time.Time) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if exp, ok := m.leases[name]; ok && exp.After(m.Now()) {
		return false, nil
	}
	m.leases[name] = until
	return true, nil
}

// GetTokens implements Store.
func (m *Memory) GetTokens(_ context.Context) (*SealedTokens, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.tokens == nil {
		return nil, nil
	}
	t := *m.tokens
	return &t, nil
}

// PutTokens implements Store.
func (m *Memory) PutTokens(_ context.Context, sealed []byte, expectVersion int) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	cur := 0
	if m.tokens != nil {
		cur = m.tokens.Version
	}
	if cur != expectVersion {
		return ErrConflict
	}
	m.tokens = &SealedTokens{Sealed: sealed, Version: cur + 1}
	return nil
}

// GetBlob implements Store.
func (m *Memory) GetBlob(_ context.Context, key string) ([]byte, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.blobs[key], nil
}

// PutBlob implements Store.
func (m *Memory) PutBlob(_ context.Context, key string, b []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.blobs[key] = b
	return nil
}
