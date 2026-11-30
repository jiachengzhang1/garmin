import Toybox.Lang;
import Toybox.WatchUi;

// Formatting that follows the watch's own unit settings.
(:glance)
module Fmt {

    function temp(c as Float or Null) as String {
        if (c == null) {
            return "--";
        }
        if (Settings.metric()) {
            return c.format("%.0f") + "°";
        }
        return (c * 9.0 / 5.0 + 32.0).format("%.0f") + "°";
    }

    // Set-point temperatures show halves in Celsius (21.5°).
    function setTemp(c as Float) as String {
        if (Settings.metric()) {
            return c.format("%.1f") + "°";
        }
        return (c * 9.0 / 5.0 + 32.0).format("%.0f") + "°F";
    }

    function distance(km as Number or Null) as String {
        if (km == null) {
            return "";
        }
        if (Settings.metricDistance()) {
            return km.toString() + " km";
        }
        return (km.toFloat() / 1.609344).format("%.0f") + " mi";
    }

    function age(sec as Number or Null) as String {
        if (sec == null) {
            return WatchUi.loadResource(Rez.Strings.NoData) as String;
        }
        if (sec < 60) {
            return WatchUi.loadResource(Rez.Strings.JustNow) as String;
        }
        var s;
        if (sec < 3600) {
            s = (sec / 60).toString() + " min";
        } else if (sec < 86400) {
            s = (sec / 3600).toString() + " h";
        } else {
            s = (sec / 86400).toString() + " d";
        }
        return Lang.format(WatchUi.loadResource(Rez.Strings.UpdatedAgo) as String, [s]);
    }

    function shortAge(sec as Number or Null) as String {
        if (sec == null) {
            return "";
        }
        if (sec < 60) {
            return "now";
        }
        if (sec < 3600) {
            return (sec / 60).toString() + "m";
        }
        if (sec < 86400) {
            return (sec / 3600).toString() + "h";
        }
        return (sec / 86400).toString() + "d";
    }

    function seatLevel(l as Number or Null) as String {
        if (l == null || l == 0) {
            return WatchUi.loadResource(Rez.Strings.LevelOff) as String;
        }
        if (l == 1) {
            return WatchUi.loadResource(Rez.Strings.LevelLow) as String;
        }
        if (l == 2) {
            return WatchUi.loadResource(Rez.Strings.LevelMed) as String;
        }
        return WatchUi.loadResource(Rez.Strings.LevelHigh) as String;
    }
}
