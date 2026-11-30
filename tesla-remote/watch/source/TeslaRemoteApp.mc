import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

(:glance)
class TeslaRemoteApp extends Application.AppBase {

    // True in the full app (not the glance), where Bluetooth may be in use.
    private var _full as Boolean = false;

    function initialize() {
        AppBase.initialize();
    }

    // Never called in glance mode, so it may use the full app's views.
    (:typecheck(disableGlanceCheck))
    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        _full = true;
        // Not paired yet, or a new pairing code was entered (re-pairing).
        if (!Settings.isPaired() || Settings.pairCode().length() == 6) {
            var setup = new SetupView();
            return [setup, new SetupDelegate(setup)];
        }
        var home = new HomeView();
        return [home, new HomeDelegate(home)];
    }

    // Leaving the app: hang up any Bluetooth connection to the car.
    // (The glance never touches Bluetooth, and can't see that code.)
    (:typecheck(disableGlanceCheck))
    function onStop(state as Dictionary?) as Void {
        if (_full && gBle != null) {
            (gBle as BleKey).close();
        }
    }

    // The glance only reads the saved status: no network, no car wake-ups.
    function getGlanceView() as [WatchUi.GlanceView] or [WatchUi.GlanceView, WatchUi.GlanceViewDelegate] or Null {
        return [new TeslaGlanceView()];
    }

    // Called when you save settings in Garmin Connect (e.g. a new pairing code).
    // A new pairing code entered while the app is open: pair right away.
    (:typecheck(disableGlanceCheck))
    function onSettingsChanged() as Void {
        if (Settings.pairCode().length() == 6) {
            var setup = new SetupView();
            WatchUi.switchToView(setup, new SetupDelegate(setup), WatchUi.SLIDE_IMMEDIATE);
            return;
        }
        WatchUi.requestUpdate();
    }
}
