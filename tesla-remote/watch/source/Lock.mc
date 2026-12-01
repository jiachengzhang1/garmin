import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// The home screen's Lock / Unlock: picks the way to the car by itself, and
// switches ONCE to the other way if the first one never reached the car.
//   Car just answered over Bluetooth, or no phone → Bluetooth first.
//   Otherwise → phone (server) first.
// Lock and unlock are safe to repeat, so a switch can't do the opposite of
// what you asked. Unlock safety checks (allowed, on wrist, hold) are done once,
// before this starts, and cover both ways.
module Lock {
    function run(action as Symbol, bleFirst as Boolean) as Void {
        var view = new ProgressView(WatchUi.loadResource(action == :unlock ? Rez.Strings.PressToUnlock : Rez.Strings.PressToLock) as String);
        var runner = new LockRunner(action, view);
        WatchUi.pushView(view, new ProgressDelegate(runner.method(:cancel)), WatchUi.SLIDE_UP);
        runner.start(bleFirst);
    }

    // How far a failed phone attempt got.
    const NOT_SENT = 0;    // certainly never left the watch
    const MAYBE_SENT = 1;  // no answer: the server may still run it (up to ~90 s later)
    const JOB_ENDED = 2;   // the server's job ended without the car doing it

    // May a stalled phone attempt switch to Bluetooth? (Tested.)
    // Lock always may (a late lock from the server is harmless). Unlock never
    // while the server might still run it, and only soon after the press:
    // never an unlock long after you gave up waiting, or one the watch says failed.
    function phoneMayHandOver(action as Symbol, stage as Number, msSincePress as Number) as Boolean {
        if (action == :lock) {
            return true;
        }
        return stage != MAYBE_SENT && msSincePress <= LockRunner.UNLOCK_SWITCH_MS;
    }

    // Until when a phone unlock may still be on its way at the server.
    var _unlockPendingUntil as Number = 0;

    function phoneUnlockPending() as Boolean {
        return _unlockPendingUntil != 0 && System.getTimer() < _unlockPendingUntil;
    }

    function setUnlockPending(on as Boolean) as Void {
        _unlockPendingUntil = on ? System.getTimer() + UNLOCK_PENDING_MS : 0;
    }

    const UNLOCK_PENDING_MS = 120000; // the server acts within ~90 s of receiving a command, or never

    // May a Bluetooth attempt that sent nothing switch to the phone? (Tested.)
    // Not when you said no to the watch's Bluetooth prompt or pressed BACK;
    // unlock only soon after the press.
    function bleMayHandOver(action as Symbol, code as String, msSincePress as Number) as Boolean {
        if (code.equals("declined") || code.equals("cancelled")) {
            return false;
        }
        return action == :lock || msSincePress <= LockRunner.UNLOCK_SWITCH_MS;
    }
}

class LockRunner {

    static const UNLOCK_SWITCH_MS = 45000;

    private var _action as Symbol;
    private var _view as ProgressView;
    private var _pressedAt as Number;
    private var _phone as CommandRunner or Null = null;
    private var _ble as BleRunner or Null = null;
    private var _switched as Boolean = false;
    private var _cancelled as Boolean = false;
    private var _phoneFail as Array or Null = null; // [title, hint, phoneIcon]: shown if Bluetooth can't find the car either

    function initialize(action as Symbol, view as ProgressView) {
        _action = action;
        _view = view;
        _pressedAt = System.getTimer();
    }

    function start(bleFirst as Boolean) as Void {
        if (bleFirst) {
            startBle();
        } else {
            startPhone();
        }
    }

    private function startPhone() as Void {
        var r = new CommandRunner(_action == :unlock ? "cmd=unlock" : "cmd=lock", _view, method(:onPhoneDone));
        if (_action == :unlock) {
            Lock.setUnlockPending(true); // cleared once the server confirms it (see HomeView.bleFirst)
        }
        if (!_switched && BleKeyStore.ready()) {
            r.handOver = method(:onPhoneStuck);
        }
        _phone = r;
        r.start();
    }

    private function startBle() as Void {
        var r = new BleRunner(_action, _view);
        r.handOver = method(:onBleStuck); // also after a switch: to show the phone's problem
        _ble = r;
        r.start();
    }

    // The server confirmed the car did it: the button flips at once, even if
    // Tesla's copy of the car's state lags behind.
    function onPhoneDone(ok as Boolean) as Void {
        if (ok) {
            Cache.setLocked(_action == :lock, true);
            if (_action == :unlock) {
                Lock.setUnlockPending(false);
            }
        }
    }

    function onPhoneStuck(title as String, hint as String or Null, phone as Boolean, stage as Number) as Boolean {
        if (_switched || _cancelled || !BleKeyStore.ready() ||
            !Lock.phoneMayHandOver(_action, stage, System.getTimer() - _pressedAt)) {
            return false;
        }
        _switched = true;
        if (stage == Lock.NOT_SENT && _action == :unlock) {
            Lock.setUnlockPending(false); // it never left the watch
        }
        // Shown if Bluetooth can't find the car either. A lock that may have
        // reached the server may still happen: say so rather than "failed".
        if (stage == Lock.MAYBE_SENT) {
            _phoneFail = [WatchUi.loadResource(Rez.Strings.ErrMaybe) as String, WatchUi.loadResource(Rez.Strings.HintMaybe) as String, false];
        } else {
            _phoneFail = [title, hint, phone];
        }
        _phone = null;
        BleDebug.mark("phone way failed: trying Bluetooth");
        _view.setNote(WatchUi.loadResource(Rez.Strings.NoteTryingBt) as String);
        startBle();
        return true;
    }

    // Bluetooth failed before sending anything.
    function onBleStuck(code as String) as Boolean {
        if (_cancelled) {
            return false;
        }
        if (_switched) {
            // Second try (after the phone) found no car: the phone's problem is
            // the one to show.
            if (_phoneFail != null && (code.equals("not_found") || code.equals("no_answer") || code.equals("busy"))) {
                var f = _phoneFail as Array;
                _view.setFailure(f[1] as String or Null, f[2] as Boolean);
                _view.setStep(ProgressView.STEP_FAILED, f[0] as String);
                Commands.vibe(false);
                return true;
            }
            return false;
        }
        if (!System.getDeviceSettings().phoneConnected ||
            !Lock.bleMayHandOver(_action, code, System.getTimer() - _pressedAt)) {
            return false;
        }
        _switched = true;
        _ble = null;
        _view.setNote(WatchUi.loadResource(Rez.Strings.NoteTryingPhone) as String);
        startPhone();
        return true;
    }

    // BACK.
    function cancel() as Void {
        _cancelled = true;
        if (_phone != null) {
            (_phone as CommandRunner).cancel();
        }
        if (_ble != null) {
            (_ble as BleRunner).cancel();
        }
    }
}
