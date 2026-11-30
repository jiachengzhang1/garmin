// Package features is the single list of commands the server knows about.
//
// Every command belongs to a feature group. A command is accepted only when its
// group is switched on in the server config (FEATURES env var). Anything not in
// this list is refused, so there is no "anything goes" passthrough to Tesla.
package features

import (
	"fmt"
	"net/url"
	"sort"
	"strconv"
	"strings"
)

// Group is a feature you can switch on or off.
type Group string

// Feature groups. Status (reading the car) is always on.
const (
	Status   Group = "status"
	Lock     Group = "lock"
	Unlock   Group = "unlock"
	Climate  Group = "climate"
	Charging Group = "charging"
	Sentry   Group = "sentry"
)

// AllGroups lists every switchable group, used to validate config.
var AllGroups = []Group{Lock, Unlock, Climate, Charging, Sentry}

// Spec describes one command.
type Spec struct {
	Name  string
	Group Group
	// Repeatable means sending it twice is harmless, so it is safe to retry
	// once automatically after a temporary error.
	Repeatable bool
	// Alert means the owner gets a notification every time it runs.
	Alert bool
	// Wakes means the command needs the car awake (all real commands do).
	Wakes bool
	// validate checks and normalises arguments.
	validate func(url.Values) (Args, error)
}

// Args are validated command arguments.
type Args struct {
	TempC    float32 // set_temp, preset_warm, preset_cool
	Seat     string  // "d" driver or "p" passenger
	Level    int     // seat heat 0..3
	On       bool    // wheel_heat
	LimitPct int     // charge_limit
	// preset_warm extras (default on): heat driver seat / steering wheel.
	WarmSeat  bool
	WarmWheel bool
}

func noArgs(url.Values) (Args, error) { return Args{}, nil }

func tempArg(v url.Values) (Args, error) {
	t, err := strconv.ParseFloat(v.Get("t"), 32)
	if err != nil {
		return Args{}, fmt.Errorf("t: not a number")
	}
	// Tesla accepts 15–28 °C. Round to 0.5 like the car's own UI.
	if t < 15 || t > 28 {
		return Args{}, fmt.Errorf("t: must be 15..28")
	}
	return Args{TempC: float32(roundHalf(t))}, nil
}

func roundHalf(f float64) float64 { return float64(int(f*2+0.5)) / 2 }

// warmArgs: t plus optional s=0/1 (seat) and w=0/1 (wheel), default 1.
func warmArgs(v url.Values) (Args, error) {
	a, err := tempArg(v)
	if err != nil {
		return a, err
	}
	flag := func(k string) (bool, error) {
		switch v.Get(k) {
		case "", "1":
			return true, nil
		case "0":
			return false, nil
		}
		return false, fmt.Errorf("%s: must be 0 or 1", k)
	}
	if a.WarmSeat, err = flag("s"); err != nil {
		return a, err
	}
	a.WarmWheel, err = flag("w")
	return a, err
}

func seatArg(v url.Values) (Args, error) {
	seat := v.Get("seat")
	if seat != "d" && seat != "p" {
		return Args{}, fmt.Errorf("seat: must be d or p")
	}
	lvl, err := strconv.Atoi(v.Get("level"))
	if err != nil || lvl < 0 || lvl > 3 {
		return Args{}, fmt.Errorf("level: must be 0..3")
	}
	return Args{Seat: seat, Level: lvl}, nil
}

func onArg(v url.Values) (Args, error) {
	switch v.Get("on") {
	case "1":
		return Args{On: true}, nil
	case "0":
		return Args{On: false}, nil
	}
	return Args{}, fmt.Errorf("on: must be 0 or 1")
}

func limitArg(v url.Values) (Args, error) {
	p, err := strconv.Atoi(v.Get("pct"))
	if err != nil || p < 50 || p > 100 {
		return Args{}, fmt.Errorf("pct: must be 50..100")
	}
	return Args{LimitPct: p}, nil
}

var catalog = map[string]Spec{
	"refresh":           {Group: Status, Repeatable: true, Wakes: true, validate: noArgs},
	"lock":              {Group: Lock, Repeatable: true, Wakes: true, validate: noArgs},
	"unlock":            {Group: Unlock, Repeatable: true, Alert: true, Wakes: true, validate: noArgs},
	"climate_on":        {Group: Climate, Repeatable: true, Wakes: true, validate: noArgs},
	"climate_off":       {Group: Climate, Repeatable: true, Wakes: true, validate: noArgs},
	"set_temp":          {Group: Climate, Repeatable: true, Wakes: true, validate: tempArg},
	"defrost_on":        {Group: Climate, Repeatable: true, Wakes: true, validate: noArgs},
	"defrost_off":       {Group: Climate, Repeatable: true, Wakes: true, validate: noArgs},
	"seat_heat":         {Group: Climate, Repeatable: true, Wakes: true, validate: seatArg},
	"wheel_heat":        {Group: Climate, Repeatable: true, Wakes: true, validate: onArg},
	"preset_warm":       {Group: Climate, Repeatable: true, Wakes: true, validate: warmArgs},
	"preset_cool":       {Group: Climate, Repeatable: true, Wakes: true, validate: tempArg},
	"charge_port_open":  {Group: Charging, Repeatable: true, Alert: true, Wakes: true, validate: noArgs},
	"charge_port_close": {Group: Charging, Repeatable: true, Wakes: true, validate: noArgs},
	"charge_start":      {Group: Charging, Repeatable: true, Wakes: true, validate: noArgs},
	"charge_stop":       {Group: Charging, Repeatable: true, Wakes: true, validate: noArgs},
	"charge_limit":      {Group: Charging, Repeatable: true, Wakes: true, validate: limitArg},
	"sentry_on":         {Group: Sentry, Repeatable: true, Wakes: true, validate: noArgs},
	"sentry_off":        {Group: Sentry, Repeatable: true, Alert: true, Wakes: true, validate: noArgs},
}

func init() {
	for name, s := range catalog {
		s.Name = name
		catalog[name] = s
	}
}

// Lookup returns the spec for a command name.
func Lookup(name string) (Spec, bool) {
	s, ok := catalog[name]
	return s, ok
}

// Names returns every known command name, sorted.
func Names() []string {
	out := make([]string, 0, len(catalog))
	for n := range catalog {
		out = append(out, n)
	}
	sort.Strings(out)
	return out
}

// Validate checks the command's arguments.
func (s Spec) Validate(v url.Values) (Args, error) { return s.validate(v) }

// Set is the set of enabled groups.
type Set map[Group]bool

// Parse reads a comma-separated list like "lock,climate". Unknown names are an
// error so a typo in config can't silently leave something switched on/off.
func Parse(csv string) (Set, error) {
	set := Set{Status: true}
	for _, raw := range strings.Split(csv, ",") {
		name := Group(strings.TrimSpace(strings.ToLower(raw)))
		if name == "" {
			continue
		}
		known := name == Status
		for _, g := range AllGroups {
			if g == name {
				known = true
			}
		}
		if !known {
			return nil, fmt.Errorf("unknown feature %q", name)
		}
		set[name] = true
	}
	return set, nil
}

// Allows reports whether a command's group is switched on.
func (s Set) Allows(spec Spec) bool { return s[spec.Group] }

// List returns enabled groups, sorted, for the watch to show/hide screens.
func (s Set) List() []string {
	out := []string{}
	for g, on := range s {
		if on {
			out = append(out, string(g))
		}
	}
	sort.Strings(out)
	return out
}
