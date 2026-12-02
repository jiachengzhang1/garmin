import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// One-line summary in the widget loop, e.g. "Locked · 78%" / "12° · 5m".
// Reads saved data only, so it costs no battery or data.
(:glance)
class TeslaGlanceView extends WatchUi.GlanceView {

    function initialize() {
        WatchUi.GlanceView.initialize();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var st = Cache.load();
        var h = dc.getHeight();
        dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, h * 0.28, Graphics.FONT_GLANCE, WatchUi.loadResource(Rez.Strings.AppName) as String,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (st == null) {
            dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
            dc.drawText(0, h * 0.72, Graphics.FONT_GLANCE, WatchUi.loadResource(Rez.Strings.GlanceNoData) as String,
                        Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }
        var locked = Cache.bool(st, "lk");
        var bat = Cache.num(st, "bat");
        var line = "";
        if (locked != null) {
            line = WatchUi.loadResource(locked ? Rez.Strings.Locked : Rez.Strings.Unlocked) as String;
        }
        if (bat != null) {
            line += (line.length() > 0 ? " · " : "") + bat.toString() + "%";
        }
        var inside = Cache.float(st, "tin");
        if (inside != null) {
            line += " · " + Fmt.temp(inside);
        }
        var age = Fmt.shortAge(Cache.ageSeconds());
        if (age.length() > 0) {
            line += " · " + age;
        }
        dc.setColor(Screen.c(locked == false ? Graphics.COLOR_ORANGE : Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, h * 0.72, Graphics.FONT_GLANCE, line, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}
