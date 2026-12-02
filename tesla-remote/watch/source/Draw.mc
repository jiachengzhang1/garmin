import Toybox.Graphics;
import Toybox.Lang;

// Small drawing helpers. Every state is shown as icon + word, never color alone.
module Draw {

    // Padlock: shackle open (shifted up) when unlocked.
    function padlock(dc as Graphics.Dc, cx as Number, cy as Number, locked as Boolean, color as Graphics.ColorType) as Void {
        dc.setColor(Screen.c(color), Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(4);
        var lift = locked ? 0 : 7;
        dc.drawArc(cx, cy - 6 - lift, 8, Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
        dc.drawLine(cx - 8, cy - 6 - lift, cx - 8, cy - 2 - (locked ? 0 : lift));
        dc.drawLine(cx + 8, cy - 6 - lift, cx + 8, cy - 2);
        dc.fillRoundedRectangle(cx - 12, cy - 2, 24, 18, 4);
        dc.setPenWidth(1);
    }

    // Bluetooth rune (about 12×18 px).
    function bluetooth(dc as Graphics.Dc, cx as Number, cy as Number, color as Graphics.ColorType) as Void {
        dc.setColor(Screen.c(color), Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(cx, cy - 9, cx, cy + 9);
        dc.drawLine(cx, cy - 9, cx + 5, cy - 4);
        dc.drawLine(cx + 5, cy - 4, cx - 5, cy + 5);
        dc.drawLine(cx, cy + 9, cx + 5, cy + 4);
        dc.drawLine(cx + 5, cy + 4, cx - 5, cy - 5);
        dc.setPenWidth(1);
    }

    // Which way a lock/unlock goes: the phone or Bluetooth icon, then the
    // text, centred together on (cx, cy).
    function route(dc as Graphics.Dc, cx as Number, cy as Number, text as String, ble as Boolean,
                   color as Graphics.ColorType) as Void {
        var font = Graphics.FONT_XTINY;
        var tw = dc.getTextWidthInPixels(text, font);
        var x0 = cx - (tw + 22) / 2;
        if (ble) {
            bluetooth(dc, x0 + 6, cy, color);
        } else {
            phone(dc, x0 + 6, cy, color, false);
        }
        dc.setColor(Screen.c(color), Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0 + 22, cy, font, text, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Small phone outline (about 12×20 px); crossed = struck through (no phone).
    function phone(dc as Graphics.Dc, cx as Number, cy as Number, color as Graphics.ColorType, crossed as Boolean) as Void {
        dc.setColor(Screen.c(color), Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawRoundedRectangle(cx - 6, cy - 10, 12, 20, 3);
        dc.drawLine(cx - 2, cy + 6, cx + 2, cy + 6);
        if (crossed) {
            dc.drawLine(cx - 9, cy + 10, cx + 9, cy - 10);
        }
        dc.setPenWidth(1);
    }

    // Bigger phone icon for full-screen messages.
    function bigPhone(dc as Graphics.Dc, cx as Number, cy as Number, crossed as Boolean) as Void {
        dc.setColor(Screen.c(Graphics.COLOR_ORANGE), Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(5);
        dc.drawRoundedRectangle(cx - 18, cy - 30, 36, 60, 8);
        dc.drawLine(cx - 6, cy + 20, cx + 6, cy + 20);
        if (crossed) {
            dc.drawLine(cx - 28, cy + 30, cx + 28, cy - 30);
        }
        dc.setPenWidth(1);
    }

    function checkMark(dc as Graphics.Dc, cx as Number, cy as Number, size as Number) as Void {
        dc.setColor(Screen.c(Graphics.COLOR_GREEN), Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(8);
        dc.drawLine(cx - size, cy, cx - size / 3, cy + size * 2 / 3);
        dc.drawLine(cx - size / 3, cy + size * 2 / 3, cx + size, cy - size * 2 / 3);
        dc.setPenWidth(1);
    }

    function cross(dc as Graphics.Dc, cx as Number, cy as Number, size as Number) as Void {
        dc.setColor(Screen.c(Graphics.COLOR_RED), Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(8);
        dc.drawLine(cx - size, cy - size, cx + size, cy + size);
        dc.drawLine(cx - size, cy + size, cx + size, cy - size);
        dc.setPenWidth(1);
    }

    // Ring around the screen edge: track + filled part (0..1).
    function ring(dc as Graphics.Dc, fraction as Float, color as Graphics.ColorType, width as Number) as Void {
        var cx = dc.getWidth() / 2;
        var cy = dc.getHeight() / 2;
        var r = (cx < cy ? cx : cy) - width / 2 - 4; // (rectangular screens: the shorter side)
        dc.setPenWidth(width);
        if (!Screen.mono()) { // (black-and-white: no track, or the fill wouldn't show)
            dc.setColor(Screen.c(Graphics.COLOR_DK_GRAY), Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(cx, cy, r);
        }
        if (fraction > 0.0) {
            var f = fraction > 1.0 ? 1.0 : fraction;
            dc.setColor(Screen.c(color), Graphics.COLOR_TRANSPARENT);
            if (f >= 0.999) {
                dc.drawCircle(cx, cy, r);
            } else {
                dc.drawArc(cx, cy, r, Graphics.ARC_CLOCKWISE, 90, 90 - (360.0 * f).toNumber());
            }
        }
        dc.setPenWidth(1);
    }

    // Wrapped text in a box (for messages).
    function wrapped(dc as Graphics.Dc, text as String, font as Graphics.FontType, cy as Number, width as Number, color as Graphics.ColorType) as Void {
        var fitted = Screen.fit(dc, text, font, width, dc.getHeight() / 3);
        dc.setColor(Screen.c(color), Graphics.COLOR_TRANSPARENT);
        dc.drawText(dc.getWidth() / 2, cy, font, fitted, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function batteryColor(pct as Number) as Graphics.ColorType {
        if (pct <= 20) {
            return Graphics.COLOR_RED;
        }
        if (pct <= 40) {
            return Graphics.COLOR_YELLOW;
        }
        return Graphics.COLOR_GREEN;
    }
}
