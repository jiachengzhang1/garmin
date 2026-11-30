import Toybox.Application;
import Toybox.Lang;
import Toybox.System;

// Reads the app's settings (set in Garmin Connect on the phone, or on the watch)
// and what the server says is enabled. A feature shows only if BOTH allow it.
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

    function serverUrl() as String {
        var u = str("serverUrl");
        // Drop trailing slashes/spaces typed on the phone.
        var chars = u.toCharArray();
        var n = chars.size();
        while (n > 0 && (chars[n - 1] == '/' || chars[n - 1] == ' ')) {
            n--;
        }
        return n == chars.size() ? u : (u.substring(0, n) as String);
    }

    function isPaired() as Boolean {
        return Storage.getValue("deviceId") instanceof String && Storage.getValue("secret") instanceof String;
    }

    function pairCode() as String {
        return str("pairCode");
    }

    function clearPairCode() as Void {
        Properties.setValue("pairCode", "");
    }

    // Server's list of enabled features, saved from the last status reply.
    function serverAllows(feature as String) as Boolean {
        var f = Storage.getValue("features");
        if (!(f instanceof Array)) {
            // Before the first reply, hide unlock (safe default) and show the rest.
            return !feature.equals("unlock");
        }
        for (var i = 0; i < f.size(); i++) {
            if (feature.equals(f[i])) {
                return true;
            }
        }
        return false;
    }

    function saveServerFeatures(f as Array) as Void {
        Storage.setValue("features", f as Array<Storage.ValueType>);
    }

    function showClimate() as Boolean { return flag("showClimate", true) && serverAllows("climate"); }
    function showCharging() as Boolean { return flag("showCharging", true) && serverAllows("charging"); }
    function showSentry() as Boolean { return flag("showSentry", true) && serverAllows("sentry"); }
    function canUnlock() as Boolean { return serverAllows("unlock"); }
    function canLock() as Boolean { return serverAllows("lock"); }
    function holdToUnlock() as Boolean { return flag("holdToUnlock", true); }
    function wristCheck() as Boolean { return flag("wristCheck", true); }
    function warmSeat() as Boolean { return flag("warmSeat", true); }
    function warmWheel() as Boolean { return flag("warmWheel", true); }

    function tempC() as Float {
        var v = Properties.getValue("tempC");
        if (v instanceof Float || v instanceof Number || v instanceof Double) {
            var t = (v as Numeric).toFloat();
            if (t >= 15.0 && t <= 28.0) {
                return t;
            }
        }
        return 21.0;
    }

    function setTempC(t as Float) as Void {
        Properties.setValue("tempC", t);
    }

    function metric() as Boolean {
        return System.getDeviceSettings().temperatureUnits == System.UNIT_METRIC;
    }

    function metricDistance() as Boolean {
        return System.getDeviceSettings().distanceUnits == System.UNIT_METRIC;
    }
}
