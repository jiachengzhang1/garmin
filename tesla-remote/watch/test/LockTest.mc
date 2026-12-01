import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.Test;

// The lock state the car itself told the watch (Bluetooth, or a confirmed
// lock/unlock) beats an OLDER copy from the server, never a newer one.
(:test)
function cacheKeepsNewerLockState(logger as Logger) as Boolean {
    var mine = { "lk" => true, "lkAt" => 1000, "bat" => 50 };
    // Server copy from before: keep "locked".
    var older = Cache.merge(mine, { "lk" => false, "at" => 990, "bat" => 60 });
    Test.assert(Cache.bool(older, "lk") == true);
    Test.assert(Cache.num(older, "lkAt") == 1000);
    Test.assert(Cache.num(older, "bat") == 60); // everything else comes from the server
    // Server copy from after (someone used the Tesla app): theirs wins.
    var newer = Cache.merge(mine, { "lk" => false, "at" => 1010 });
    Test.assert(Cache.bool(newer, "lk") == false);
    Test.assert(Cache.num(newer, "lkAt") == null);
    // No time on the server copy: can't be shown newer, keep ours.
    Test.assert(Cache.bool(Cache.merge(mine, { "lk" => false }), "lk") == true);
    // Nothing learned over Bluetooth: the server's word as is.
    Test.assert(Cache.bool(Cache.merge({ "lk" => true }, { "lk" => false, "at" => 5 }), "lk") == false);
    Test.assert(Cache.bool(Cache.merge(null, { "lk" => false, "at" => 5 }), "lk") == false);
    return true;
}

// Only failures where the server never got the request may switch to Bluetooth.
// A refusal the server made (revoked, not allowed, too many) never does.
(:test)
function phoneFailuresThatMaySwitch(logger as Logger) as Boolean {
    // Certainly never sent: the only ones an unlock may switch on.
    Test.assert(Errors.neverSent(Communications.BLE_CONNECTION_UNAVAILABLE));
    Test.assert(Errors.neverSent(ApiClient.ERR_BUSY));
    Test.assert(!Errors.neverSent(Communications.NETWORK_REQUEST_TIMED_OUT)); // may have reached the server
    Test.assert(!Errors.neverSent(Communications.BLE_HOST_TIMEOUT));
    Test.assert(!Errors.neverSent(502));
    Test.assert(Errors.neverReached(Communications.BLE_CONNECTION_UNAVAILABLE));
    Test.assert(Errors.neverReached(Communications.NETWORK_REQUEST_TIMED_OUT));
    Test.assert(Errors.neverReached(ApiClient.ERR_BUSY));
    Test.assert(Errors.neverReached(502));
    Test.assert(!Errors.neverReached(Communications.SECURE_CONNECTION_REQUIRED));
    Test.assert(!Errors.neverReached(400));
    Test.assert(!Errors.neverReached(401));
    Test.assert(!Errors.neverReached(403));
    Test.assert(!Errors.neverReached(409));
    Test.assert(!Errors.neverReached(429));
    Test.assert(Errors.jobCanHandOver("asleep"));
    Test.assert(Errors.jobCanHandOver("maybe"));
    Test.assert(!Errors.jobCanHandOver("disabled"));
    Test.assert(!Errors.jobCanHandOver("expired"));
    Test.assert(!Errors.jobCanHandOver("bad_args"));
    return true;
}

// Never a surprise unlock: an unlock switches only if the server can't still
// run it, and only soon after the press. Lock may always switch.
(:test)
function unlockSwitchesOnlySafely(logger as Logger) as Boolean {
    Test.assert(Lock.phoneMayHandOver(:unlock, Lock.NOT_SENT, 1000));
    Test.assert(Lock.phoneMayHandOver(:unlock, Lock.JOB_ENDED, 30000));
    Test.assert(!Lock.phoneMayHandOver(:unlock, Lock.MAYBE_SENT, 1000)); // server may still unlock later
    Test.assert(!Lock.phoneMayHandOver(:unlock, Lock.NOT_SENT, LockRunner.UNLOCK_SWITCH_MS + 1));
    Test.assert(!Lock.phoneMayHandOver(:unlock, Lock.JOB_ENDED, LockRunner.UNLOCK_SWITCH_MS + 1));
    Test.assert(Lock.phoneMayHandOver(:lock, Lock.MAYBE_SENT, 110000));
    // Bluetooth → phone: never after you declined the prompt or pressed BACK.
    Test.assert(Lock.bleMayHandOver(:unlock, "not_found", 36000));
    Test.assert(!Lock.bleMayHandOver(:unlock, "not_found", LockRunner.UNLOCK_SWITCH_MS + 1));
    Test.assert(!Lock.bleMayHandOver(:lock, "declined", 1000));
    Test.assert(!Lock.bleMayHandOver(:unlock, "cancelled", 1000));
    Test.assert(Lock.bleMayHandOver(:lock, "not_found", 200000));
    return true;
}

// The debug log goes to the server oldest-first, in chunks, and only what the
// server took is marked sent; new lines keep coming meanwhile.
(:test)
function debugUploadQueue(logger as Logger) as Boolean {
    BleDebug.clear();
    Test.assertEqual(BleDebug.unsentCount(), 0);
    for (var i = 0; i < 5; i++) {
        BleDebug.put("line " + i.toString());
    }
    Test.assertEqual(BleDebug.unsentCount(), 5);
    var c = BleDebug.nextUnsent(3, 1000);
    Test.assertEqual(c.size(), 3);
    Test.assertEqual(c[0], "line 0");
    BleDebug.put("line 5"); // arrives while the chunk is on its way
    BleDebug.markSent(3);
    c = BleDebug.nextUnsent(40, 1000);
    Test.assertEqual(c.size(), 3);
    Test.assertEqual(c[0], "line 3");
    Test.assertEqual(c[2], "line 5");
    // Size cap: at least one line, never past maxChars after that.
    Test.assertEqual(BleDebug.nextUnsent(40, 8).size(), 1);
    BleDebug.markSent(99);
    Test.assertEqual(BleDebug.unsentCount(), 0);
    BleDebug.clear();
    Application.Storage.deleteValue(BleDebug.KEY);
    Application.Storage.deleteValue(BleDebug.KEY_UNSENT);
    BleDebug._lines = null;
    return true;
}

// Debug lines are sent as plain ASCII, so the signed bytes are the same on
// both sides ("…" in the log used to be the only non-ASCII character).
(:test)
function debugUploadIsAscii(logger as Logger) as Boolean {
    Test.assertEqual(DebugUploader.ascii("scan for S1a2b…"), "scan for S1a2b...");
    Test.assertEqual(DebugUploader.ascii("connecting…"), "connecting...");
    Test.assertEqual(DebugUploader.ascii("tab\there"), "tab?here");
    Test.assertEqual(DebugUploader.ascii("plain 1.2s"), "plain 1.2s");
    return true;
}

// Key edition: the VIN typed in the settings. Never a "VIN" that can't be one.
(:test)
function vinFromSettings(logger as Logger) as Boolean {
    Test.assert("5YJ3E1EA7KF123456".equals(BleKeyStore.normalizeVin("5yj3e1ea7kf123456")));
    Test.assert("5YJ3E1EA7KF123456".equals(BleKeyStore.normalizeVin(" 5YJ3E1EA7 KF-123456 ")));
    Test.assert(BleKeyStore.normalizeVin("") == null);
    Test.assert(BleKeyStore.normalizeVin("5YJ3E1EA7KF12345") == null);   // 16
    Test.assert(BleKeyStore.normalizeVin("5YJ3E1EA7KF1234567") == null); // 18
    Test.assert(BleKeyStore.normalizeVin("5YJ3E1EA7KF12345O") == null);  // O is never in a VIN
    Test.assert(BleKeyStore.normalizeVin("5YJ3E1EA7KF12345!") == null);
    return true;
}
