import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Bluetooth key > Debug log: the last BleDebug lines, newest at the bottom.
// UP/DOWN (or swipe) scrolls, START clears, BACK closes.
class BleDebugView extends WatchUi.View {

    private var _rows as Array<String> or Null = null;   // wrapped display rows
    private var _top as Number = -1;                     // first row shown (-1 = show the end)
    private var _visible as Number = 10;

    function initialize() {
        View.initialize();
    }

    function onShow() as Void {
        debugUploader().flush(); // anything waiting goes to the server now
    }

    function reload() as Void {
        _rows = null;
        _top = -1;
        WatchUi.requestUpdate();
    }

    function scroll(pages as Number) as Void {
        if (_rows == null) {
            return;
        }
        var maxTop = (_rows as Array<String>).size() - _visible;
        if (maxTop < 0) {
            maxTop = 0;
        }
        var top = (_top < 0 ? maxTop : _top) + pages * (_visible - 1);
        _top = top < 0 ? 0 : (top > maxTop ? maxTop : top);
        WatchUi.requestUpdate();
    }

    // Break each log line into rows that fit the width (long hex is cut hard).
    private function wrap(dc as Graphics.Dc, width as Number) as Array<String> {
        var out = [] as Array<String>;
        var lines = BleDebug.lines();
        // Start from an estimate, then shrink: few width measurements per row.
        var sample = "abcdefghijklmnopqrstuvwxyz0123456789";
        var charW = dc.getTextWidthInPixels(sample, Graphics.FONT_XTINY) / sample.length();
        var guess = charW > 0 ? width / charW + 2 : 40;
        for (var i = 0; i < lines.size(); i++) {
            var rest = lines[i];
            var indent = "";
            while (rest.length() > 0) {
                var n = rest.length() < guess ? rest.length() : guess;
                while (n > 1 && dc.getTextWidthInPixels(indent + rest.substring(0, n) as String, Graphics.FONT_XTINY) > width) {
                    n--;
                }
                // prefer breaking at a space
                if (n < rest.length()) {
                    var cut = n;
                    while (cut > n / 2 && !" ".equals(rest.substring(cut - 1, cut))) {
                        cut--;
                    }
                    if (cut > n / 2) {
                        n = cut;
                    }
                }
                out.add(indent + rest.substring(0, n) as String);
                rest = rest.substring(n, rest.length()) as String;
                indent = "  ";
            }
        }
        return out;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Screen.c(Graphics.COLOR_BLUE), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.1, Graphics.FONT_XTINY, BleUi.str(Rez.Strings.BtDebug), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        if (_rows == null) {
            _rows = wrap(dc, (w * 0.76).toNumber());
        }
        var rows = _rows as Array<String>;
        if (rows.size() == 0) {
            Draw.wrapped(dc, BleUi.str(Rez.Strings.BtDebugEmpty), Graphics.FONT_XTINY, h / 2, (w * 0.72).toNumber(), Graphics.COLOR_LT_GRAY);
            return;
        }
        var lh = dc.getFontHeight(Graphics.FONT_XTINY);
        var y0 = (h * 0.17).toNumber();
        _visible = ((h * 0.71).toNumber()) / lh;
        var top = _top;
        if (top < 0) {
            top = rows.size() - _visible;
            if (top < 0) {
                top = 0;
            }
        }
        var x = (w * 0.12).toNumber();
        for (var i = 0; i < _visible && top + i < rows.size(); i++) {
            var row = rows[top + i];
            var head = row.length() >= 2 && "==".equals(row.substring(0, 2));
            dc.setColor(Screen.c(head ? Graphics.COLOR_YELLOW : Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
            dc.drawText(x, y0 + i * lh, Graphics.FONT_XTINY, row, Graphics.TEXT_JUSTIFY_LEFT);
        }
        var last = top + _visible < rows.size() ? top + _visible : rows.size();
        dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
        var footer = last.toString() + "/" + rows.size().toString();
        if (Edition.PHONE) {
            // Also: how much is still waiting to go to the server (`make watch-log`).
            var n = BleDebug.unsentCount();
            footer += " · " + (n == 0 ? BleUi.str(Rez.Strings.DbgAllSent) : Lang.format(BleUi.str(Rez.Strings.DbgToSend), [n]));
        }
        dc.drawText(cx, h * 0.92, Graphics.FONT_XTINY, footer, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class BleDebugDelegate extends WatchUi.BehaviorDelegate {
    private var _view as BleDebugView;

    function initialize(view as BleDebugView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onNextPage() as Boolean {
        _view.scroll(1);
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.scroll(-1);
        return true;
    }

    function onSelect() as Boolean {
        WatchUi.pushView(new WatchUi.Confirmation(BleUi.str(Rez.Strings.BtDebugClear)), new BleDebugClearDelegate(_view), WatchUi.SLIDE_LEFT);
        return true;
    }
}

class BleDebugClearDelegate extends WatchUi.ConfirmationDelegate {
    private var _view as BleDebugView;

    function initialize(view as BleDebugView) {
        ConfirmationDelegate.initialize();
        _view = view;
    }

    function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            BleDebug.clear();
            _view.reload();
        }
        return true;
    }
}
