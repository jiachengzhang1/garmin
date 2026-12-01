import Toybox.Application;
import Toybox.Lang;
import Toybox.System;

// Reads the app's settings (set in Garmin Connect on the phone, or on the watch).
// Shared by both editions; Tesla Remote's server settings and the server's
// feature list are in source-phone/SettingsPhone.mc.
(:glance)
module Settings {

    function str(key as String) as String {
        var v = Properties.getValue(key);
        return (v instanceof String) ? v : "";
    }

    function flag(key as String, dflt as Boolean) as Boolean {
        var v = Properties.getValue(key);
        return (v instanceof Boolean) ? v : dflt;
    }

    function holdToUnlock() as Boolean { return flag("holdToUnlock", true); }
    function wristCheck() as Boolean { return flag("wristCheck", true); }
    function metric() as Boolean {
        return System.getDeviceSettings().temperatureUnits == System.UNIT_METRIC;
    }

    function metricDistance() as Boolean {
        return System.getDeviceSettings().distanceUnits == System.UNIT_METRIC;
    }
}
