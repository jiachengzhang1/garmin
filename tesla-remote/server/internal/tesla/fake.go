package tesla

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"tesla-remote/server/internal/features"
)

// Fake is a pretend car for local development (watch simulator) and tests.
// It starts asleep, takes WakeDelay to wake, and remembers what you set.
type Fake struct {
	mu        sync.Mutex
	WakeDelay time.Duration
	FailNext  error // if set, the next Execute returns it once
	// FailAlways makes these commands always fail (local testing of error screens).
	FailAlways map[string]bool
	Executed   []string

	awakeAt  time.Time
	awake    bool
	locked   bool
	climate  bool
	defrost  bool
	setC     float64
	seatD    int
	seatP    int
	wheel    bool
	sentry   bool
	port     bool
	charging bool
	limit    int
}

// NewFake returns a fake car: locked, 78% battery, asleep.
func NewFake() *Fake {
	return &Fake{WakeDelay: 3 * time.Second, locked: true, setC: 21, limit: 80}
}

// State implements Car.
func (f *Fake) State(context.Context) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if !f.awake && !f.awakeAt.IsZero() && time.Now().After(f.awakeAt) {
		f.awake = true
	}
	if f.awake {
		return "online", nil
	}
	return "asleep", nil
}

// Wake implements Car.
func (f *Fake) Wake(context.Context) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if !f.awake && f.awakeAt.IsZero() {
		f.awakeAt = time.Now().Add(f.WakeDelay)
	}
	return nil
}

// CachedData implements Car.
func (f *Fake) CachedData(context.Context) ([]byte, error) { return f.data(), nil }

// LiveData implements Car.
func (f *Fake) LiveData(ctx context.Context) ([]byte, error) {
	if s, _ := f.State(ctx); s != "online" {
		return nil, ErrAsleep
	}
	return f.data(), nil
}

// Execute implements Car.
func (f *Fake) Execute(ctx context.Context, spec features.Spec, a features.Args) error {
	if s, _ := f.State(ctx); s != "online" {
		return ErrAsleep
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.FailNext != nil {
		err := f.FailNext
		f.FailNext = nil
		return err
	}
	if f.FailAlways[spec.Name] {
		return errors.New("pretend car refused " + spec.Name)
	}
	f.Executed = append(f.Executed, spec.Name)
	switch spec.Name {
	case "lock":
		f.locked = true
	case "unlock":
		f.locked = false
	case "climate_on":
		f.climate = true
	case "climate_off":
		f.climate, f.defrost, f.seatD, f.seatP, f.wheel = false, false, 0, 0, false
	case "set_temp":
		f.setC = float64(a.TempC)
	case "defrost_on":
		f.climate, f.defrost = true, true
	case "defrost_off":
		f.defrost = false
	case "seat_heat":
		if a.Seat == "p" {
			f.seatP = a.Level
		} else {
			f.seatD = a.Level
		}
	case "wheel_heat":
		f.wheel = a.On
	case "preset_warm":
		f.climate, f.setC = true, float64(a.TempC)
		if a.WarmSeat {
			f.seatD = 3
		}
		if a.WarmWheel {
			f.wheel = true
		}
	case "preset_cool":
		f.climate, f.setC, f.seatD = true, float64(a.TempC), 0
	case "charge_port_open":
		f.port = true
	case "charge_port_close":
		f.port = false
	case "charge_start":
		f.charging = true
	case "charge_stop":
		f.charging = false
	case "charge_limit":
		f.limit = a.LimitPct
	case "sentry_on":
		f.sentry = true
	case "sentry_off":
		f.sentry = false
	}
	return nil
}

func (f *Fake) data() []byte {
	f.mu.Lock()
	defer f.mu.Unlock()
	ts := time.Now().UnixMilli()
	chg := "Disconnected"
	if f.charging {
		chg = "Charging"
	}
	defMode := 0
	if f.defrost {
		defMode = 2
	}
	b, _ := json.Marshal(map[string]any{"response": map[string]any{
		"charge_state": map[string]any{"timestamp": ts, "battery_level": 78, "battery_range": 241.3,
			"charging_state": chg, "charge_limit_soc": f.limit, "charge_port_door_open": f.port},
		"climate_state": map[string]any{"timestamp": ts, "is_climate_on": f.climate, "inside_temp": 12.5,
			"outside_temp": 4.0, "driver_temp_setting": f.setC, "defrost_mode": defMode,
			"seat_heater_left": f.seatD, "seat_heater_right": f.seatP, "steering_wheel_heater": f.wheel},
		"vehicle_state": map[string]any{"timestamp": ts, "locked": f.locked, "sentry_mode": f.sentry},
	}})
	return b
}
