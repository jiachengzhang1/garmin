import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// Watch Key for Tesla (key edition): the watch is a Bluetooth key for your
// own car. Nothing leaves the watch except Bluetooth to the car.
(:glance)
class KeyApp extends Application.AppBase {

    private var _full as Boolean = false; // the full app (not the glance) is running

    function initialize() {
        AppBase.initialize();
    }

    (:typecheck(disableGlanceCheck))
    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        _full = true;
        KeyVin.sync();
        startAutopilot(); // (does nothing except in the device sweep's simulator build)
        var home = new KeyHomeView();
        return [home, new KeyHomeDelegate(home)];
    }

    // Leaving the app: hang up any Bluetooth connection to the car.
    (:typecheck(disableGlanceCheck))
    function onStop(state as Dictionary?) as Void {
        if (_full && gBle != null) {
            (gBle as BleKey).close();
        }
    }

    // The glance only shows the saved lock state: no Bluetooth.
    function getGlanceView() as [WatchUi.GlanceView] or [WatchUi.GlanceView, WatchUi.GlanceViewDelegate] or Null {
        return [new TeslaGlanceView()];
    }

    // The VIN (or a safety switch) was changed in Garmin Connect.
    (:typecheck(disableGlanceCheck))
    function onSettingsChanged() as Void {
        if (_full) { // (never in the glance: it can't see the Bluetooth key code)
            KeyVin.sync();
        }
        WatchUi.requestUpdate();
    }
}

// The car's VIN comes from the app settings (Garmin Connect on the phone).
module KeyVin {
    // A VIN is typed in the settings but can't be one.
    var badInSettings as Boolean = false;

    // Settings → the VIN the Bluetooth key uses. (Tested.)
    //   a different VIN: a different car, set up again (BleKeyStore.saveVin)
    //   cleared, or not a VIN: no car at all, so no Lock/Unlock until fixed
    //   (e.g. you sold the car and cleared it).
    function sync() as Void {
        var raw = Properties.getValue("vin");
        var typed = (raw instanceof String) ? raw : "";
        var vin = BleKeyStore.normalizeVin(typed);
        badInSettings = vin == null && typed.length() > 0;
        if (vin != null) {
            BleKeyStore.saveVin(vin);
        } else if (BleKeyStore.vin() != null) {
            BleKeyStore.forgetCar();
        }
    }
}

// Every build except the device sweep's autopilot build (see source-sim/Autopilot.mc).
(:noautopilot)
function startAutopilot() as Void {
}
