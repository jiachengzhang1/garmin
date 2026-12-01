import Toybox.Lang;

// Which app this build is. The phone edition (Tesla Remote): your own server
// through the phone, plus the Bluetooth key. See source-key/Edition.mc.
module Edition {
    const PHONE = true;

    // Unlock is allowed only if YOUR server says so (its feature switch).
    function unlockAllowed() as Boolean {
        return Settings.serverAllows("unlock");
    }

    // (The VIN comes from your server here: no extra setup advice.)
    function setupHint(code as String) as String or Null {
        return null;
    }
}
