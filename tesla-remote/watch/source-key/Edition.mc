import Toybox.Lang;
import Toybox.WatchUi;

// Which app this build is. The key edition (for friends): the watch is a
// Bluetooth key for the owner's own car. No server, no phone link, no
// internet permission. See source-phone/Edition.mc.
module Edition {
    const PHONE = false;
    // No debug features in the public app: no Debug log or Scan test in the
    // menu, and nothing recorded or printed (BleDebug does nothing).
    const DEBUG = false;

    // Unlock can be switched off in the app settings (on by default). The
    // other unlock checks (hold, on the wrist) apply as well.
    function unlockAllowed() as Boolean {
        return Settings.flag("allowUnlock", true);
    }

    // Extra advice when the setup check fails: the VIN is part of the car's
    // signed answer, so a mistyped VIN fails exactly like this.
    function setupHint(code as String) as String or Null {
        if (code.equals("bad_signature") || code.equals("key") || code.equals("decode") ||
            code.equals("missing") || code.equals("wrong_car") || code.equals("timeout")) {
            return WatchUi.loadResource(Rez.Strings.KeyCheckVin) as String;
        }
        return null;
    }
}
