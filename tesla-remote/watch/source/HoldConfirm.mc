import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// "Hold START to confirm" screen: unlock from a menu, and (phone edition)
// risky actions such as opening the charge port.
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
        Draw.ring(dc, hold.progress, Graphics.COLOR_ORANGE, Screen.px(dc, 16));
        Draw.wrapped(dc, _label, Graphics.FONT_MEDIUM, dc.getHeight() / 2, (dc.getWidth() * 0.7).toNumber(), Graphics.COLOR_WHITE);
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
