package tesla

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/teslamotors/vehicle-command/pkg/account"
	"github.com/teslamotors/vehicle-command/pkg/cache"
	"github.com/teslamotors/vehicle-command/pkg/connector/inet"
	"github.com/teslamotors/vehicle-command/pkg/protocol"
	"github.com/teslamotors/vehicle-command/pkg/vehicle"

	"tesla-remote/server/internal/features"
)

// Errors the worker turns into short codes for the watch.
var (
	ErrAsleep     = errors.New("car is asleep or offline")
	ErrNoCache    = errors.New("no cached data for car")
	ErrKeyMissing = errors.New("car does not have this app's key")
	ErrAuth       = errors.New("tesla rejected our login")
	ErrMaybe      = errors.New("command may or may not have run")
)

// Car is everything the server needs from the car. Fleet is the real one,
// Fake is for local development and tests.
type Car interface {
	// State returns "online", "asleep" or "offline" without waking the car.
	State(ctx context.Context) (string, error)
	Wake(ctx context.Context) error
	// CachedData returns Tesla's last stored data; never wakes the car.
	CachedData(ctx context.Context) ([]byte, error)
	// LiveData asks the (awake) car directly.
	LiveData(ctx context.Context) ([]byte, error)
	Execute(ctx context.Context, spec features.Spec, args features.Args) error
}

// SessionStore persists the signed-session handshake between runs, which
// saves a round trip to the car on every command.
type SessionStore interface {
	Load(ctx context.Context) []byte
	Save(ctx context.Context, b []byte)
}

// Fleet is the real Tesla Fleet API.
type Fleet struct {
	BaseURL  string // e.g. https://fleet-api.prd.na.vn.cloud.tesla.com
	VIN      string
	Tokens   *TokenManager
	Key      protocol.ECDHPrivateKey
	Sessions SessionStore
	HTTP     *http.Client
}

const userAgent = "tesla-remote/1.0"

func (f *Fleet) http() *http.Client {
	if f.HTTP != nil {
		return f.HTTP
	}
	return &http.Client{Timeout: 20 * time.Second}
}

func (f *Fleet) do(ctx context.Context, method, path string) ([]byte, error) {
	tok, err := f.Tokens.Access(ctx)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, method, f.BaseURL+path, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("User-Agent", userAgent)
	res, err := f.http().Do(req)
	if err != nil {
		return nil, fmt.Errorf("%s %s: %w", method, path, err)
	}
	defer func() { _ = res.Body.Close() }()
	body, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil {
		return nil, err
	}
	switch res.StatusCode {
	case http.StatusOK:
		return body, nil
	case http.StatusRequestTimeout:
		return nil, ErrAsleep
	case http.StatusUnauthorized, http.StatusForbidden:
		return nil, fmt.Errorf("%w (HTTP %d)", ErrAuth, res.StatusCode)
	case http.StatusNotFound, http.StatusPreconditionFailed:
		return nil, fmt.Errorf("%w (HTTP %d)", ErrNoCache, res.StatusCode)
	}
	return nil, fmt.Errorf("%s %s: HTTP %d", method, path, res.StatusCode)
}

// State implements Car.
func (f *Fleet) State(ctx context.Context) (string, error) {
	body, err := f.do(ctx, http.MethodGet, "/api/1/vehicles/"+f.VIN)
	if err != nil {
		return "", err
	}
	var r struct {
		Response struct {
			State string `json:"state"`
		} `json:"response"`
	}
	if err := json.Unmarshal(body, &r); err != nil {
		return "", err
	}
	return r.Response.State, nil
}

// Wake implements Car.
func (f *Fleet) Wake(ctx context.Context) error {
	_, err := f.do(ctx, http.MethodPost, "/api/1/vehicles/"+f.VIN+"/wake_up")
	if errors.Is(err, ErrAsleep) {
		return nil // a wake request on a sleeping car can itself return 408; keep polling
	}
	return err
}

// CachedData implements Car (Tesla endpoint added Nov 2026).
func (f *Fleet) CachedData(ctx context.Context) ([]byte, error) {
	return f.do(ctx, http.MethodGet, "/api/1/vehicles/"+f.VIN+"/vehicle_data_cached")
}

// LiveData implements Car. Only the blocks the watch needs (no location).
func (f *Fleet) LiveData(ctx context.Context) ([]byte, error) {
	return f.do(ctx, http.MethodGet, "/api/1/vehicles/"+f.VIN+"/vehicle_data?endpoints=charge_state%3Bclimate_state%3Bvehicle_state")
}

// Execute implements Car: signs the command with Tesla's official library.
func (f *Fleet) Execute(ctx context.Context, spec features.Spec, args features.Args) error {
	if spec.Name == "refresh" {
		return nil // nothing to send; the worker reads live data after
	}
	tok, err := f.Tokens.Access(ctx)
	if err != nil {
		return err
	}
	acct, err := account.New(tok, userAgent)
	if err != nil {
		return fmt.Errorf("tesla account: %w", err)
	}
	sessions := cache.New(4)
	if f.Sessions != nil {
		if b := f.Sessions.Load(ctx); len(b) > 0 {
			if c, err := cache.Import(bytes.NewReader(b)); err == nil {
				sessions = c
			}
		}
	}
	car, err := acct.GetVehicle(ctx, f.VIN, f.Key, sessions)
	if err != nil {
		return fmt.Errorf("get vehicle: %w", err)
	}
	if err := car.Connect(ctx); err != nil {
		return classify(err)
	}
	defer car.Disconnect()
	if err := car.StartSession(ctx, nil); err != nil {
		return classify(err)
	}
	runErr := run(ctx, car, spec, args)
	if f.Sessions != nil {
		if err := car.UpdateCachedSessions(sessions); err == nil {
			var buf bytes.Buffer
			if sessions.Export(&buf) == nil {
				f.Sessions.Save(ctx, buf.Bytes())
			}
		}
	}
	return classify(runErr)
}

func classify(err error) error {
	switch {
	case err == nil:
		return nil
	case errors.Is(err, protocol.ErrKeyNotPaired):
		return ErrKeyMissing
	case errors.Is(err, inet.ErrVehicleNotAwake):
		return ErrAsleep
	case protocol.MayHaveSucceeded(err):
		return fmt.Errorf("%w: %w", ErrMaybe, err)
	}
	return err
}

func seatLevel(l int) vehicle.Level { return vehicle.Level(l) } // 0..3 = Off, Low, Med, High

func run(ctx context.Context, car *vehicle.Vehicle, spec features.Spec, a features.Args) error {
	switch spec.Name {
	case "lock":
		return car.Lock(ctx)
	case "unlock":
		return car.Unlock(ctx)
	case "climate_on":
		return car.ClimateOn(ctx)
	case "climate_off":
		return car.ClimateOff(ctx)
	case "set_temp":
		return car.ChangeClimateTemp(ctx, a.TempC, a.TempC)
	case "defrost_on":
		return car.SetPreconditioningMax(ctx, true, false)
	case "defrost_off":
		return car.SetPreconditioningMax(ctx, false, false)
	case "seat_heat":
		pos := vehicle.SeatFrontLeft
		if a.Seat == "p" {
			pos = vehicle.SeatFrontRight
		}
		return car.SetSeatHeater(ctx, map[vehicle.SeatPosition]vehicle.Level{pos: seatLevel(a.Level)})
	case "wheel_heat":
		return car.SetSteeringWheelHeater(ctx, a.On)
	case "preset_warm":
		// Seat and wheel heat only work once climate is on, so order matters.
		if err := car.ClimateOn(ctx); err != nil {
			return err
		}
		if err := car.ChangeClimateTemp(ctx, a.TempC, a.TempC); err != nil {
			return err
		}
		if a.WarmSeat {
			if err := car.SetSeatHeater(ctx, map[vehicle.SeatPosition]vehicle.Level{vehicle.SeatFrontLeft: vehicle.LevelHigh}); err != nil {
				return err
			}
		}
		if a.WarmWheel {
			return car.SetSteeringWheelHeater(ctx, true)
		}
		return nil
	case "preset_cool":
		if err := car.ClimateOn(ctx); err != nil {
			return err
		}
		if err := car.ChangeClimateTemp(ctx, a.TempC, a.TempC); err != nil {
			return err
		}
		return car.SetSeatHeater(ctx, map[vehicle.SeatPosition]vehicle.Level{vehicle.SeatFrontLeft: vehicle.LevelOff})
	case "charge_port_open":
		return car.ChargePortOpen(ctx)
	case "charge_port_close":
		return car.ChargePortClose(ctx)
	case "charge_start":
		return car.ChargeStart(ctx)
	case "charge_stop":
		return car.ChargeStop(ctx)
	case "charge_limit":
		return car.ChangeChargeLimit(ctx, int32(a.LimitPct)) //nolint:gosec // validated to 50..100
	case "sentry_on":
		return car.SetSentryMode(ctx, true)
	case "sentry_off":
		return car.SetSentryMode(ctx, false)
	}
	return fmt.Errorf("no handler for command %q", spec.Name)
}

// ValidatePublicKeyPEM checks text is a P-256 PUBLIC key (what Tesla expects
// at /.well-known/appspecific/com.tesla.3p.public-key.pem) and nothing else.
func ValidatePublicKeyPEM(pemText []byte) error {
	if bytes.Contains(pemText, []byte("PRIVATE")) {
		return errors.New("public key: refusing to serve something that mentions PRIVATE")
	}
	block, rest := pem.Decode(pemText)
	if block == nil || block.Type != "PUBLIC KEY" || len(bytes.TrimSpace(rest)) > 0 {
		return errors.New("public key: expected exactly one 'PUBLIC KEY' PEM block")
	}
	k, err := x509.ParsePKIXPublicKey(block.Bytes)
	if err != nil {
		return fmt.Errorf("public key: %w", err)
	}
	ec, ok := k.(*ecdsa.PublicKey)
	if !ok || ec.Curve != elliptic.P256() {
		return errors.New("public key: must be P-256 (prime256v1)")
	}
	return nil
}

// PublicKeyBytes returns a validated public key PEM as raw uncompressed
// P-256 bytes (04||X||Y), the same form as ECDHPrivateKey.PublicBytes().
func PublicKeyBytes(pemText []byte) ([]byte, error) {
	if err := ValidatePublicKeyPEM(pemText); err != nil {
		return nil, err
	}
	block, _ := pem.Decode(pemText)
	k, err := x509.ParsePKIXPublicKey(block.Bytes)
	if err != nil {
		return nil, fmt.Errorf("public key: %w", err)
	}
	ec, err := k.(*ecdsa.PublicKey).ECDH()
	if err != nil {
		return nil, fmt.Errorf("public key: %w", err)
	}
	return ec.Bytes(), nil
}

// ParsePrivateKeyPEM reads the car key (prime256v1) from PEM text, so the key
// can come straight from Secrets Manager without touching disk.
func ParsePrivateKeyPEM(pemText []byte) (protocol.ECDHPrivateKey, error) {
	block, _ := pem.Decode(pemText)
	if block == nil {
		return nil, errors.New("private key: not PEM")
	}
	var scalar []byte
	switch block.Type {
	case "EC PRIVATE KEY":
		k, err := x509.ParseECPrivateKey(block.Bytes)
		if err != nil {
			return nil, err
		}
		if k.Curve != elliptic.P256() {
			return nil, errors.New("private key: must be a P-256 (prime256v1) EC key")
		}
		b, err := k.Bytes()
		if err != nil {
			return nil, err
		}
		scalar = b
	case "PRIVATE KEY":
		k, err := x509.ParsePKCS8PrivateKey(block.Bytes)
		if err != nil {
			return nil, err
		}
		ec, ok := k.(*ecdsa.PrivateKey)
		if !ok || ec.Curve != elliptic.P256() {
			return nil, errors.New("private key: must be a P-256 (prime256v1) EC key")
		}
		b, err := ec.Bytes()
		if err != nil {
			return nil, err
		}
		scalar = b
	default:
		return nil, fmt.Errorf("private key: unexpected PEM type %q", block.Type)
	}
	key := protocol.UnmarshalECDHPrivateKey(scalar)
	if key == nil {
		return nil, errors.New("private key: invalid P-256 key")
	}
	return key, nil
}
