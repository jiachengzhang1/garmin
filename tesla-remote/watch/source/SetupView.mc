import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// First run: explains setup, or trades the 6-digit pairing code for this
// watch's secret. The code is cleared from settings right after.
class SetupView extends WatchUi.View {

    private var _msg as String or Null = null;
    private var _busy as Boolean = false;

    function initialize() {
        View.initialize();
    }

    function onShow() as Void {
        tryPair();
    }

    function tryPair() as Void {
        var code = Settings.pairCode();
        if (_busy || code.length() != 6) {
            WatchUi.requestUpdate();
            return;
        }
        _busy = true;
        _msg = WatchUi.loadResource(Rez.Strings.Pairing) as String;
        WatchUi.requestUpdate();
        getApi().pair(code, method(:onPair));
    }

    function onPair(code as Number, data as Dictionary or Null) as Void {
        _busy = false;
        // A code works once. Forget it once the SERVER has answered (used,
        // wrong, expired or locked); keep it after a network hiccup so START
        // can retry without retyping.
        if (code == 200 || code == 403 || code == 400) {
            Settings.clearPairCode();
        }
        if (code == 200 && data != null && data["id"] instanceof String && data["secret"] instanceof String) {
            Storage.setValue("deviceId", data["id"] as String);
            Storage.setValue("secret", data["secret"] as String);
            Commands.vibe(true);
            var home = new HomeView();
            WatchUi.switchToView(home, new HomeDelegate(home), WatchUi.SLIDE_LEFT);
            return;
        }
        // Code problems need a new code; anything else (no phone, no internet) just a retry.
        var hint = (code == 400 || code == 403 || Errors.needsAction(code)) ? Errors.hint(code, data) : null;
        _msg = Errors.http(code, data) + "\n" + (hint != null ? hint as String : WatchUi.loadResource(Rez.Strings.SetupRetry) as String);
        Commands.vibe(false);
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 0.18, Graphics.FONT_SMALL, WatchUi.loadResource(Rez.Strings.SetupTitle) as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        Draw.wrapped(dc, WatchUi.loadResource(Rez.Strings.SetupBody) as String, Graphics.FONT_XTINY, (h * 0.48).toNumber(), (w * 0.78).toNumber(), Graphics.COLOR_WHITE);
        if (_msg != null) {
            Draw.wrapped(dc, _msg as String, Graphics.FONT_XTINY, (h * 0.78).toNumber(), (w * 0.6).toNumber(), _busy ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_ORANGE);
        }
    }
}

class SetupDelegate extends WatchUi.BehaviorDelegate {
    private var _view as SetupView;

    function initialize(view as SetupView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    // START retries after you've entered a new code on the phone.
    function onSelect() as Boolean {
        _view.tryPair();
        return true;
    }
}
