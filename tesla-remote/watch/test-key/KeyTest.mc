import Toybox.Application;
import Toybox.Cryptography;
import Toybox.System;
import Toybox.Lang;
import Toybox.Test;

// Key edition safety rules (run with sim-key.jungle by `make test`).

function keyTestReset() as Void {
    Storage.deleteValue("vin");
    Storage.deleteValue("bleReady");
    Storage.deleteValue("carPub");
    Storage.deleteValue("status");
    Properties.setValue("vin", "5YJ3E1EA7KF123456"); // the simulator's preset test VIN (resources-key-sim)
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

// The whole conversation with the simulator's pretend car, on whatever watch
// this runs on: proves the Bluetooth key's crypto (P-256, AES-GCM) and protocol
// work within that watch's API and memory limits. (`make test-devices`)
(:test)
function keyPretendCarFlow(logger as Logger) as Boolean {
    var vin = "5YJ3E1EA7KF123456"; // made-up test VIN
    var car = new PretendCar(vin, false);
    var kp = new Cryptography.KeyPair({ :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 });
    var pub = TeslaKey.publicRaw(kp);
    Test.assert(car.handle(TeslaProto.addKeyRequest(pub)) == null);
    var s = new TeslaSession(vin);
    var uuid = Bytes.random(16);
    var reply = car.handle(TeslaProto.sessionRequest(pub, Bytes.random(16), uuid)) as ByteArray;
    Test.assert(s.acceptSessionInfo(reply, kp, uuid) == null);
    var unlock = s.command(TeslaProto.rkePlain(TeslaProto.RKE_UNLOCK), pub, Bytes.random(16), Bytes.random(16),
        Bytes.random(12), s.carNow() + 15);
    Test.assert(s.checkReply(car.handle(unlock) as ByteArray) == null);
    Test.assert(car.locked == false);
    var lock = s.command(TeslaProto.rkePlain(TeslaProto.RKE_LOCK), pub, Bytes.random(16), Bytes.random(16),
        Bytes.random(12), s.carNow() + 15);
    Test.assert(s.checkReply(car.handle(lock) as ByteArray) == null);
    Test.assert(car.locked == true);
    var st = System.getSystemStats();
    logger.debug("memory used " + (st.usedMemory / 1024).toString() + " of " + (st.totalMemory / 1024).toString() + " KB");
    return true;
}

// Only watches whose Connect IQ has Bluetooth can be a key (tools/test-devices.sh
// also only picks those; this catches one added by hand).
(:test)
function keyWatchHasBluetooth(logger as Logger) as Boolean {
    Test.assert(Toybox has :BluetoothLowEnergy);
    return true;
}
