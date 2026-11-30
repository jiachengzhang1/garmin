import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Number picker: UP/DOWN (or tap top/bottom) to change, START (or tap middle) to set.
// Used for temperature (0.5 °C steps) and charge limit (5 % steps).
class ValuePickerView extends WatchUi.View {

    var value as Float;
    private var _title as String;
    private var _min as Float;
    private var _max as Float;
    private var _step as Float;
    private var _kind as Symbol;
    private var _item as WatchUi.MenuItem or Null;

    function initialize(title as String, start as Float, min as Float, max as Float, step as Float, kind as Symbol,
                        item as WatchUi.MenuItem or Null) {
        View.initialize();
        _title = title;
        _min = min;
        _max = max;
        _step = step;
        _kind = kind;
        _item = item;
        value = start;
    }

    function change(dir as Number) as Void {
        var v = value + dir * _step;
        if (v < _min) {
            v = _min;
        }
        if (v > _max) {
            v = _max;
        }
        value = v;
        WatchUi.requestUpdate();
    }

    function text() as String {
        return _kind == :temp ? Fmt.setTemp(value) : value.toNumber().toString() + "%";
    }

    private function labelSync() as DoneCallback or Null {
        return _item != null ? new SubLabelSync(_item as WatchUi.MenuItem, text()).method(:done) : null;
    }

    function confirm() as Void {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        if (_kind == :temp) {
            Settings.setTempC(value);
            Commands.runThen("cmd=set_temp&t=" + value.format("%.1f"), _title, labelSync());
        } else {
            Commands.runThen("cmd=charge_limit&pct=" + value.toNumber().toString(), _title, labelSync());
        }
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.14, Graphics.FONT_XTINY, _title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        // Big + and − targets for touch.
        dc.setColor(value < _max ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.28, Graphics.FONT_LARGE, "+", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.5, Graphics.FONT_NUMBER_MEDIUM, text(), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(value > _min ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.72, Graphics.FONT_LARGE, "-", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var hint = Graphics.fitTextToArea(WatchUi.loadResource(Rez.Strings.AdjustHint) as String, Graphics.FONT_XTINY, (w * 0.6).toNumber(), (h * 0.1).toNumber(), true);
        dc.drawText(cx, h * 0.87, Graphics.FONT_XTINY, hint, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class ValuePickerDelegate extends WatchUi.BehaviorDelegate {

    private var _view as ValuePickerView;

    function initialize(view as ValuePickerView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onPreviousPage() as Boolean {
        _view.change(1);
        return true;
    }

    function onNextPage() as Boolean {
        _view.change(-1);
        return true;
    }

    function onSelect() as Boolean {
        _view.confirm();
        return true;
    }

    // Touch: top third = +, bottom third = −, middle = set.
    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var y = evt.getCoordinates()[1];
        var h = System.getDeviceSettings().screenHeight;
        if (y < h / 3) {
            _view.change(1);
        } else if (y > h * 2 / 3) {
            _view.change(-1);
        } else {
            _view.confirm();
        }
        return true;
    }
}

// "Hold START to confirm" screen for risky actions other than unlock.
class HoldConfirmView extends WatchUi.View {

    var hold as HoldTracker;
    private var _label as String;
    private var _run as Method() as Void;

    // run: what to do once the hold completes.
    function initialize(label as String, run as Method() as Void) {
        View.initialize();
        _label = label;
        _run = run;
        hold = new HoldTracker(method(:onDone));
    }

    function onHide() as Void {
        hold.stop();
    }

    function onDone() as Void {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        _run.invoke();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        Draw.ring(dc, hold.progress, Graphics.COLOR_ORANGE, 16);
        Draw.wrapped(dc, _label, Graphics.FONT_MEDIUM, dc.getHeight() / 2, (dc.getWidth() * 0.7).toNumber(), Graphics.COLOR_WHITE);
    }
}

// A deferred phone/cloud command for the hold-to-confirm screen.
class CloudAction {
    private var _payload as String;
    private var _title as String;
    private var _onDone as DoneCallback or Null;

    function initialize(payload as String, title as String, onDone as DoneCallback or Null) {
        _payload = payload;
        _title = title;
        _onDone = onDone;
    }

    function go() as Void {
        Commands.runThen(_payload, _title, _onDone);
    }
}

class HoldConfirmDelegate extends WatchUi.BehaviorDelegate {

    private var _view as HoldConfirmView;

    function initialize(view as HoldConfirmView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onKeyPressed(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            if (!_view.hold.isHolding()) { // ignore key auto-repeat
                _view.hold.begin();
            }
            return true;
        }
        return false;
    }

    function onKeyReleased(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            _view.hold.end();
            return true;
        }
        return false;
    }

    function onSelect() as Boolean {
        return true; // a quick tap/press is not enough
    }

    function onHold(evt as WatchUi.ClickEvent) as Boolean {
        _view.onDone();
        return true;
    }
}
