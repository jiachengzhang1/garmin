package tesla

import (
	"encoding/json"
	"fmt"
)

// Status is the trimmed car status sent to the watch. Short JSON keys keep the
// message tiny (~250 bytes) so it transfers fast over Bluetooth and never hits
// Garmin's response-size limit.
type Status struct {
	V        int      `json:"v"`             // format version
	At       int64    `json:"at"`            // when the car reported this (unix seconds)
	Live     bool     `json:"live"`          // true = read live from the car; false = Tesla's cached copy
	Locked   *bool    `json:"lk,omitempty"`  // doors locked
	Battery  *int     `json:"bat,omitempty"` // %
	RangeKm  *int     `json:"rng,omitempty"` // estimated range, km
	Charging string   `json:"chg,omitempty"` // Charging, Complete, Stopped, Disconnected, …
	Limit    *int     `json:"lim,omitempty"` // charge limit %
	PortOpen *bool    `json:"port,omitempty"`
	Climate  *bool    `json:"cl,omitempty"`
	Defrost  *bool    `json:"def,omitempty"`
	InsideC  *float64 `json:"tin,omitempty"`
	OutsideC *float64 `json:"tout,omitempty"`
	SetC     *float64 `json:"tset,omitempty"`
	SeatD    *int     `json:"shd,omitempty"`
	SeatP    *int     `json:"shp,omitempty"`
	Wheel    *bool    `json:"wh,omitempty"`
	Sentry   *bool    `json:"sen,omitempty"`
}

// vehicleData is the part of Tesla's vehicle_data / vehicle_data_cached reply we use.
type vehicleData struct {
	Response struct {
		ChargeState *struct {
			Timestamp          int64    `json:"timestamp"`
			BatteryLevel       *int     `json:"battery_level"`
			BatteryRange       *float64 `json:"battery_range"` // miles
			ChargingState      string   `json:"charging_state"`
			ChargeLimitSOC     *int     `json:"charge_limit_soc"`
			ChargePortDoorOpen *bool    `json:"charge_port_door_open"`
		} `json:"charge_state"`
		ClimateState *struct {
			Timestamp           int64    `json:"timestamp"`
			IsClimateOn         *bool    `json:"is_climate_on"`
			InsideTemp          *float64 `json:"inside_temp"`
			OutsideTemp         *float64 `json:"outside_temp"`
			DriverTempSetting   *float64 `json:"driver_temp_setting"`
			DefrostMode         *int     `json:"defrost_mode"`
			IsFrontDefrosterOn  *bool    `json:"is_front_defroster_on"`
			SeatHeaterLeft      *int     `json:"seat_heater_left"`
			SeatHeaterRight     *int     `json:"seat_heater_right"`
			SteeringWheelHeater *bool    `json:"steering_wheel_heater"`
		} `json:"climate_state"`
		VehicleState *struct {
			Timestamp  int64 `json:"timestamp"`
			Locked     *bool `json:"locked"`
			SentryMode *bool `json:"sentry_mode"`
		} `json:"vehicle_state"`
	} `json:"response"`
}

const milesToKm = 1.609344

// Trim turns Tesla's large vehicle-data reply into a small Status.
func Trim(raw []byte, live bool) (Status, error) {
	var vd vehicleData
	if err := json.Unmarshal(raw, &vd); err != nil {
		return Status{}, fmt.Errorf("vehicle data: %w", err)
	}
	s := Status{V: 1, Live: live}
	newest := int64(0)
	if c := vd.Response.ChargeState; c != nil {
		s.Battery, s.Limit, s.PortOpen, s.Charging = c.BatteryLevel, c.ChargeLimitSOC, c.ChargePortDoorOpen, c.ChargingState
		if c.BatteryRange != nil {
			km := int(*c.BatteryRange*milesToKm + 0.5)
			s.RangeKm = &km
		}
		newest = max(newest, c.Timestamp)
	}
	if c := vd.Response.ClimateState; c != nil {
		s.Climate, s.InsideC, s.OutsideC, s.SetC = c.IsClimateOn, c.InsideTemp, c.OutsideTemp, c.DriverTempSetting
		s.SeatD, s.SeatP, s.Wheel = c.SeatHeaterLeft, c.SeatHeaterRight, c.SteeringWheelHeater
		switch {
		case c.DefrostMode != nil:
			on := *c.DefrostMode > 0
			s.Defrost = &on
		case c.IsFrontDefrosterOn != nil:
			s.Defrost = c.IsFrontDefrosterOn
		}
		newest = max(newest, c.Timestamp)
	}
	if v := vd.Response.VehicleState; v != nil {
		s.Locked, s.Sentry = v.Locked, v.SentryMode
		newest = max(newest, v.Timestamp)
	}
	s.At = newest / 1000 // Tesla timestamps are milliseconds
	return s, nil
}
