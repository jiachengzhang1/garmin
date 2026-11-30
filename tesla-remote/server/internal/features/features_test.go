package features

import (
	"net/url"
	"testing"
)

func TestParse(t *testing.T) {
	s, err := Parse("lock, Climate,,")
	if err != nil {
		t.Fatal(err)
	}
	if !s[Lock] || !s[Climate] || !s[Status] || s[Unlock] {
		t.Fatalf("unexpected set %v", s)
	}
	if _, err := Parse("lock,unlcok"); err == nil {
		t.Fatal("typo must be an error, not silently ignored")
	}
}

func TestValidate(t *testing.T) {
	for _, tc := range []struct {
		cmd, q string
		ok     bool
	}{
		{"set_temp", "t=21.3", true},
		{"set_temp", "t=14", false},
		{"set_temp", "t=abc", false},
		{"seat_heat", "seat=d&level=3", true},
		{"seat_heat", "seat=x&level=1", false},
		{"seat_heat", "seat=p&level=4", false},
		{"charge_limit", "pct=80", true},
		{"charge_limit", "pct=40", false},
		{"wheel_heat", "on=1", true},
		{"wheel_heat", "on=yes", false},
		{"preset_warm", "t=21", true},
		{"preset_warm", "t=21&s=0&w=1", true},
		{"preset_warm", "t=21&s=2", false},
	} {
		spec, ok := Lookup(tc.cmd)
		if !ok {
			t.Fatalf("missing %s", tc.cmd)
		}
		v, _ := url.ParseQuery(tc.q)
		_, err := spec.Validate(v)
		if (err == nil) != tc.ok {
			t.Errorf("%s?%s: err=%v, want ok=%v", tc.cmd, tc.q, err, tc.ok)
		}
	}
	a, _ := catalog["set_temp"].Validate(url.Values{"t": {"21.3"}})
	if a.TempC != 21.5 {
		t.Errorf("temp should round to 0.5: %v", a.TempC)
	}
	a, _ = catalog["preset_warm"].Validate(url.Values{"t": {"21"}, "s": {"0"}})
	if a.WarmSeat || !a.WarmWheel {
		t.Errorf("warm flags: %+v", a)
	}
}

func TestEveryCommandHasAGroupAndName(t *testing.T) {
	for _, n := range Names() {
		s, _ := Lookup(n)
		if s.Name != n || s.Group == "" || s.validate == nil {
			t.Errorf("bad spec %q: %+v", n, s)
		}
	}
}
