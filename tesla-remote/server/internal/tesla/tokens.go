// Package tesla talks to Tesla's official Fleet API: login tokens, reading the
// car's status, waking it, and sending signed commands via Tesla's own
// vehicle-command library.
package tesla

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"tesla-remote/server/internal/seal"
	"tesla-remote/server/internal/store"
)

// Tesla OAuth endpoints (see developer.tesla.com third-party-tokens docs).
const (
	AuthorizeURL = "https://auth.tesla.com/oauth2/v3/authorize"
	TokenURL     = "https://fleet-auth.prd.vn.cloud.tesla.com/oauth2/v3/token" //nolint:gosec // a URL, not a credential
	// Scopes requested. Only what the app needs: no location, no user profile.
	Scopes = "openid offline_access vehicle_device_data vehicle_cmds vehicle_charging_cmds"
)

const tokenPurpose = "tesla-tokens" //nolint:gosec // a label, not a credential

// ErrNotLoggedIn means `admin login` hasn't been run (or Tesla revoked access).
var ErrNotLoggedIn = errors.New("tesla: not logged in")

// Tokens are the Tesla OAuth tokens. Never logged.
type Tokens struct {
	Access  string    `json:"access"`
	Refresh string    `json:"refresh"`
	Expiry  time.Time `json:"expiry"`
}

// tokenResponse is Tesla's token endpoint reply.
type tokenResponse struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int    `json:"expires_in"`
	Error        string `json:"error"`
	ErrorDesc    string `json:"error_description"`
}

// OAuthClient calls Tesla's token endpoint.
type OAuthClient struct {
	ClientID     string
	ClientSecret string // only needed for the code exchange / partner token
	Audience     string // e.g. https://fleet-api.prd.na.vn.cloud.tesla.com
	HTTP         *http.Client
	TokenURL     string // override for tests
}

func (o *OAuthClient) post(ctx context.Context, form url.Values) (*tokenResponse, error) {
	u := o.TokenURL
	if u == "" {
		u = TokenURL
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, u, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	hc := o.HTTP
	if hc == nil {
		hc = &http.Client{Timeout: 15 * time.Second}
	}
	res, err := hc.Do(req)
	if err != nil {
		return nil, fmt.Errorf("token request: %w", err)
	}
	defer func() { _ = res.Body.Close() }()
	body, err := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	if err != nil {
		return nil, err
	}
	var tr tokenResponse
	if err := json.Unmarshal(body, &tr); err != nil {
		return nil, fmt.Errorf("token response (HTTP %d): not JSON", res.StatusCode)
	}
	if res.StatusCode != http.StatusOK || tr.AccessToken == "" {
		if res.StatusCode == http.StatusUnauthorized || tr.Error == "login_required" || tr.Error == "invalid_grant" {
			return nil, fmt.Errorf("%w: %s", ErrNotLoggedIn, tr.Error)
		}
		return nil, fmt.Errorf("token request failed: HTTP %d %s", res.StatusCode, tr.Error)
	}
	return &tr, nil
}

func (tr *tokenResponse) tokens(now time.Time) Tokens {
	return Tokens{Access: tr.AccessToken, Refresh: tr.RefreshToken, Expiry: now.Add(time.Duration(tr.ExpiresIn) * time.Second)}
}

// ExchangeCode trades the login code for tokens (admin login).
func (o *OAuthClient) ExchangeCode(ctx context.Context, code, redirectURI string) (Tokens, error) {
	tr, err := o.post(ctx, url.Values{
		"grant_type": {"authorization_code"}, "client_id": {o.ClientID}, "client_secret": {o.ClientSecret},
		"code": {code}, "audience": {o.Audience}, "redirect_uri": {redirectURI},
	})
	if err != nil {
		return Tokens{}, err
	}
	return tr.tokens(time.Now()), nil
}

// Refresh swaps a (single-use) refresh token for new tokens.
func (o *OAuthClient) Refresh(ctx context.Context, refresh string) (Tokens, error) {
	tr, err := o.post(ctx, url.Values{
		"grant_type": {"refresh_token"}, "client_id": {o.ClientID}, "refresh_token": {refresh},
	})
	if err != nil {
		return Tokens{}, err
	}
	t := tr.tokens(time.Now())
	if t.Refresh == "" {
		t.Refresh = refresh
	}
	return t, nil
}

// PartnerToken gets an app-level token (used once, to register the domain).
func (o *OAuthClient) PartnerToken(ctx context.Context) (string, error) {
	tr, err := o.post(ctx, url.Values{
		"grant_type": {"client_credentials"}, "client_id": {o.ClientID}, "client_secret": {o.ClientSecret},
		"audience": {o.Audience}, "scope": {"openid vehicle_device_data vehicle_cmds vehicle_charging_cmds"},
	})
	if err != nil {
		return "", err
	}
	return tr.AccessToken, nil
}

// TokenManager hands out a valid access token, refreshing when needed.
// The refresh token is single-use, so the swap is guarded by a version check:
// if two refreshes race, only one write wins and the other re-reads.
type TokenManager struct {
	Store  store.Store
	Sealer seal.Sealer
	OAuth  *OAuthClient
	Now    func() time.Time

	mu     sync.Mutex
	cached *Tokens
}

func (m *TokenManager) now() time.Time {
	if m.Now != nil {
		return m.Now()
	}
	return time.Now()
}

// Save stores tokens. expectVersion 0 = first save; use Load's version otherwise.
func (m *TokenManager) Save(ctx context.Context, t Tokens, expectVersion int) error {
	raw, err := json.Marshal(t)
	if err != nil {
		return err
	}
	sealed, err := m.Sealer.Seal(ctx, tokenPurpose, raw)
	if err != nil {
		return err
	}
	return m.Store.PutTokens(ctx, sealed, expectVersion)
}

// Load reads and decrypts stored tokens.
func (m *TokenManager) Load(ctx context.Context) (Tokens, int, error) {
	st, err := m.Store.GetTokens(ctx)
	if err != nil {
		return Tokens{}, 0, err
	}
	if st == nil {
		return Tokens{}, 0, ErrNotLoggedIn
	}
	raw, err := m.Sealer.Open(ctx, tokenPurpose, st.Sealed)
	if err != nil {
		return Tokens{}, 0, err
	}
	var t Tokens
	if err := json.Unmarshal(raw, &t); err != nil {
		return Tokens{}, 0, err
	}
	return t, st.Version, nil
}

// Access returns a valid access token. Tesla advises refreshing shortly before
// expiry; we refresh when less than 5 minutes remain.
func (m *TokenManager) Access(ctx context.Context) (string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.cached != nil && m.cached.Expiry.After(m.now().Add(5*time.Minute)) {
		return m.cached.Access, nil
	}
	t, ver, err := m.Load(ctx)
	if err != nil {
		return "", err
	}
	if t.Expiry.After(m.now().Add(5 * time.Minute)) {
		m.cached = &t
		return t.Access, nil
	}
	t, err = m.refreshLocked(ctx, t, ver)
	if err != nil {
		return "", err
	}
	return t.Access, nil
}

// ForceRefresh refreshes now (weekly job keeps the 3-month refresh token alive).
func (m *TokenManager) ForceRefresh(ctx context.Context) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	t, ver, err := m.Load(ctx)
	if err != nil {
		return err
	}
	_, err = m.refreshLocked(ctx, t, ver)
	return err
}

func (m *TokenManager) refreshLocked(ctx context.Context, old Tokens, ver int) (Tokens, error) {
	// Tesla's refresh token is single-use. The API and worker functions run
	// separately, so take a short lease in DynamoDB: only one copy refreshes;
	// the others wait and pick up the new token.
	got, err := m.Store.AcquireLease(ctx, "tesla-token-refresh", m.now().Add(30*time.Second))
	if err != nil {
		return Tokens{}, err
	}
	if !got {
		for i := 0; i < 15; i++ {
			select {
			case <-ctx.Done():
				return Tokens{}, ctx.Err()
			case <-time.After(time.Second):
			}
			t, v, lerr := m.Load(ctx)
			if lerr == nil && v != ver { // the other copy saved newer tokens
				m.cached = &t
				return t, nil
			}
		}
		return Tokens{}, errors.New("tesla token refresh: another copy is refreshing; try again")
	}
	nt, err := m.OAuth.Refresh(ctx, old.Refresh)
	if err != nil {
		return Tokens{}, err
	}
	if err := m.Save(ctx, nt, ver); err != nil {
		if errors.Is(err, store.ErrConflict) {
			// Someone else refreshed first; use theirs.
			t, _, lerr := m.Load(ctx)
			if lerr != nil {
				return Tokens{}, lerr
			}
			m.cached = &t
			return t, nil
		}
		return Tokens{}, err
	}
	m.cached = &nt
	return nt, nil
}
