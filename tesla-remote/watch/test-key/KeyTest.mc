import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// Key edition safety rules (run with sim-key.jungle by `make test`).

function keyTestReset() as Void {
    Storage.deleteValue("vin");
    Storage.deleteValue("bleReady");
    Storage.deleteValue("carPub");
    Storage.deleteValue("status");
    Properties.setValue("vin", "");
    Properties.setValue("allowUnlock", true);
    gBle = null;
}

// A different VIN is a different car: not ready, its key learned again.
(:test)
function keyNewVinNeedsSetup(logger as Logger) as Boolean {
    keyTestReset();
    Properties.setValue("vin", "5YJ3E1EA7KF123456");
    KeyVin.sync();
    Test.assert("5YJ3E1EA7KF123456".equals(BleKeyStore.vin()));
    Storage.setValue("bleReady", true);
    BleKeyStore.setCarPin([1, 2, 3]b);
    Cache.setLocked(true, true);
    Properties.setValue("vin", "7SAYGDEE1NF000001");
    KeyVin.sync();
    Test.assert("7SAYGDEE1NF000001".equals(BleKeyStore.vin()));
    Test.assert(!BleKeyStore.ready());
    Test.assert(BleKeyStore.carPin() == null);            // the old car's key is not trusted for the new one
    Test.assert(Cache.bool(Cache.load(), "lk") == null);   // nor its lock state shown
    keyTestReset();
    return true;
}

// VIN cleared (car sold) or mistyped: no car at all, so no Lock/Unlock.
(:test)
function keyClearedVinForgetsCar(logger as Logger) as Boolean {
    keyTestReset();
    Properties.setValue("vin", "5YJ3E1EA7KF123456");
    KeyVin.sync();
    Storage.setValue("bleReady", true);
    BleKeyStore.setCarPin([1, 2, 3]b);
    Properties.setValue("vin", "");
    KeyVin.sync();
    Test.assert(BleKeyStore.vin() == null);
    Test.assert(!BleKeyStore.ready());
    Test.assert(BleKeyStore.carPin() == null);
    Test.assert(!KeyVin.badInSettings);
    // A typo is treated the same, and the screen says the VIN looks wrong.
    Properties.setValue("vin", "5YJ3E1EA7KF123456");
    KeyVin.sync();
    Properties.setValue("vin", "5YJ3E1EA7KF12345O");
    KeyVin.sync();
    Test.assert(BleKeyStore.vin() == null);
    Test.assert(KeyVin.badInSettings);
    keyTestReset();
    return true;
}

// "Allow unlock" off in the settings blocks every unlock (home, menu, hold).
(:test)
function keyUnlockSwitch(logger as Logger) as Boolean {
    keyTestReset();
    Properties.setValue("allowUnlock", false);
    Test.assert(!Edition.unlockAllowed());
    Test.assert(Commands.unlockBlocked() != null);
    Properties.setValue("allowUnlock", true);
    Test.assert(Edition.unlockAllowed());
    Test.assert(!Edition.PHONE);
    keyTestReset();
    return true;
}
