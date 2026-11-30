import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

(:glance)
class TeslaRemoteApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    // Never called in glance mode, so it may use the full app's views.
    (:typecheck(disableGlanceCheck))
    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        if (!Settings.isPaired()) {
            var setup = new SetupView();
            return [setup, new SetupDelegate(setup)];
        }
        var home = new HomeView();
        return [home, new HomeDelegate(home)];
    }

    // The glance only reads the saved status: no network, no car wake-ups.
    function getGlanceView() as [WatchUi.GlanceView] or [WatchUi.GlanceView, WatchUi.GlanceViewDelegate] or Null {
        return [new TeslaGlanceView()];
    }

    // Called when you save settings in Garmin Connect (e.g. a new pairing code).
    function onSettingsChanged() as Void {
        WatchUi.requestUpdate();
    }
}
