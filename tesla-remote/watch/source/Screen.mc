import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// What kind of screen this watch has, so one layout works on all of them:
//   mono()   black-and-white screens (Instinct, Descent G1): any colour → white
//   top()    a sub-screen window in the top corner (Instinct): lay out below it
//   y()      a height fraction of the usable area
//   px()     a size that scales with the screen (designed at 454 px)
(:glance)
module Screen {

    // Usable height below which screens use their compact layout (one-line
    // headers, small font, text gets the room): all screens up to 280 px.
    const COMPACT = 300;

    var _mono as Boolean or Null = null;
    var _top as Number or Null = null;

    // The semi-octagon watches all have 1-bit black-and-white screens.
    function mono() as Boolean {
        if (_mono == null) {
            _mono = (System has :SCREEN_SHAPE_SEMI_OCTAGON) &&
                System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_SEMI_OCTAGON;
        }
        return _mono as Boolean;
    }

    // A colour as this screen can show it (on black-and-white: white).
    function c(color as Graphics.ColorType) as Graphics.ColorType {
        if (mono() && color != Graphics.COLOR_BLACK && color != Graphics.COLOR_TRANSPARENT) {
            return Graphics.COLOR_WHITE;
        }
        return color;
    }

    // Pixels taken at the top by a sub-screen window (0 if none). The
    // semi-octagon watches (Instinct) have one in the top-right corner, about
    // a third of the screen tall. (WatchUi.getSubscreen() crashes on some of
    // their firmware, so the shape decides.)
    function top() as Number {
        if (_top == null) {
            _top = mono() ? (System.getDeviceSettings().screenHeight * 0.36).toNumber() : 0;
        }
        return _top as Number;
    }

    // y for a fraction of the screen's height, kept below any sub-screen.
    function y(dc as Graphics.Dc, frac as Float) as Number {
        var t = top();
        return (t + (dc.getHeight() - t) * frac).toNumber();
    }

    // A size designed for the 454 px screen, scaled to this one (at least 1).
    function px(dc as Graphics.Dc, n as Number) as Number {
        var w = dc.getWidth() < dc.getHeight() ? dc.getWidth() : dc.getHeight();
        var v = (n * w / 454.0).toNumber();
        return v < 1 ? 1 : v;
    }

    // Text cut to fit a box, but never a box shorter than one line (on small
    // screens the system would otherwise return nothing at all).
    function fit(dc as Graphics.Dc, text as String, font as Graphics.FontType, w as Number, h as Number) as String {
        var line = dc.getFontHeight(font) + 2;
        var fitted = Graphics.fitTextToArea(text, font, w, h < line ? line : h, true);
        return fitted != null ? fitted as String : "";
    }
}
