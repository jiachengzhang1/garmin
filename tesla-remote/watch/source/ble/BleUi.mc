import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Screens for the phone-free Bluetooth key: run lock/unlock with progress,
// the "Bluetooth key" menu, and the guided key setup in the car.
module BleUi {

    function str(id as ResourceId) as String {
        return WatchUi.loadResource(id) as String;
    }

    // Lock or unlock over Bluetooth, on the usual progress screen.
    // (Callers do the unlock safety checks first.)
    function run(action as Symbol) as Void {
        var view = new ProgressView(str(action == :unlock ? Rez.Strings.PressToUnlock : Rez.Strings.PressToLock));
        var runner = new BleRunner(action, view);
        WatchUi.pushView(view, new ProgressDelegate(runner.method(:cancel)), WatchUi.SLIDE_UP);
        runner.start();
    }

    // Lock, or unlock after the safety checks (and the hold, if that's on).
    // Used by the Actions and Bluetooth key menus.
    function pick(action as Symbol, item as WatchUi.MenuItem) as Void {
        if (action == :lock) {
            run(:lock);
            return;
        }
        var blocked = Commands.unlockBlocked();
        if (blocked != null) {
            item.setSubLabel(blocked as String);
            WatchUi.requestUpdate();
            Commands.vibe(false);
        } else if (Settings.holdToUnlock()) {
            var v = new HoldConfirmView(str(Rez.Strings.HoldToUnlock), new BleAction(:unlock).method(:go));
            WatchUi.pushView(v, new HoldConfirmDelegate(v), WatchUi.SLIDE_LEFT);
        } else {
            run(:unlock);
        }
    }

    // Errors only the car can produce once a command was sent: encrypted with
    // the session key and bound to the command (see TeslaSession.checkReply).
    function signedRefusal(code as String) as Boolean {
        return code.find("nominal") == 0 || code.equals("rejected") || code.find("fault") == 0;
    }

    // What to do about a Bluetooth error.
    function hint(code as String) as String {
        var id = Rez.Strings.HintBtLink;
        if (code.equals("unconfirmed") || code.equals("wait")) {
            return str(Rez.Strings.HintBtUnconfirmed);
        } else if (code.equals("no_pin")) {
            return str(Rez.Strings.HintBtNotPaired);
        }
        if (code.equals("not_found")) {
            id = Rez.Strings.HintBtNotFound;
        } else if (code.equals("not_paired")) {
            id = Rez.Strings.HintBtNotPaired;
        } else if (code.equals("no_vin")) {
            id = Rez.Strings.HintBtNoVin;
        } else if (code.equals("wrong_car")) {
            id = Rez.Strings.HintBtWrongCar;
        } else if (code.equals("declined")) {
            id = Rez.Strings.HintBtDeclined;
        } else if (code.equals("no_answer")) {
            id = Rez.Strings.HintBtNoAnswer;
        } else if (code.equals("busy")) {
            id = Rez.Strings.HintRetry;
        } else if (code.equals("rejected") || code.equals("fault7")) {
            id = Rez.Strings.HintRefused;
        } else if (code.equals("fault1")) {
            id = Rez.Strings.HintRetry;
        } else if (code.equals("bad_signature") || code.equals("key") || code.equals("uuid") ||
                   code.equals("decode") || code.equals("missing")) {
            id = Rez.Strings.HintBtCheck;
        }
        return str(id);
    }

    // Plain-words message for a Bluetooth error code.
    function error(code as String) as String {
        var id = Rez.Strings.BtErrLink;
        if (code.equals("unconfirmed") || code.equals("wait")) {
            id = Rez.Strings.BtErrUnconfirmed;
        } else if (code.equals("no_pin")) {
            id = Rez.Strings.BtErrNoPin;
        } else if (code.equals("not_found")) {
            id = Rez.Strings.BtErrNotFound;
        } else if (code.equals("not_paired")) {
            id = Rez.Strings.BtErrNotPaired;
        } else if (code.equals("no_vin")) {
            id = Rez.Strings.BtErrNoVin;
        } else if (code.equals("wrong_car")) {
            id = Rez.Strings.BtErrWrongCar;
        } else if (code.equals("declined")) {
            id = Rez.Strings.BtErrDeclined;
        } else if (code.equals("no_answer")) {
            id = Rez.Strings.BtErrNoAnswer;
        } else if (code.equals("busy")) {
            id = Rez.Strings.ErrBusy;
        } else if (code.equals("nominal2")) {
            id = Rez.Strings.BtErrDoorOpen;
        } else if (code.equals("nominal5")) {
            id = Rez.Strings.BtErrNotPark;
        } else if (code.find("nominal") == 0) {
            id = Rez.Strings.BtErrRefused;
        } else if (code.equals("rejected") || code.equals("fault7")) {
            id = Rez.Strings.ErrFailed;
        } else if (code.equals("fault1")) {
            id = Rez.Strings.ErrBusy;
        } else if (code.equals("bad_signature") || code.equals("key") || code.equals("uuid") ||
                   code.equals("decode") || code.equals("missing")) {
            id = Rez.Strings.BtErrCheck;
        }
        var text = str(id);
        if (id == Rez.Strings.BtErrLink || code.find("fault") == 0) {
            text += " (" + code + ")"; // helps troubleshooting
        }
        return text;
    }

    function openMenu() as Void {
        var m = new WatchUi.Menu2({ :title => str(Rez.Strings.BtKey) });
        if (BleKeyStore.ready()) {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.PressToLock), null, :lock, null));
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.PressToUnlock), Settings.holdToUnlock() ? str(Rez.Strings.HoldToConfirm) : null, :unlock, null));
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtCheck), str(Rez.Strings.BtReady), :check, null));
        } else {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtSetUp), str(Rez.Strings.BtSetUpSub), :setup, null));
        }
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtSafety), null, :safety, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtScan), str(Rez.Strings.BtScanSub), :scan, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtDebug), str(Rez.Strings.BtDebugSub), :debug, null));
        if (TeslaKey.exists()) {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtRemove), str(Rez.Strings.BtRemoveSub), :forget, null));
        }
        WatchUi.pushView(m, new BleMenuDelegate(), WatchUi.SLIDE_UP);
    }
}

class BleMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :lock || id == :unlock) {
            BleUi.pick(id as Symbol, item);
        } else if (id == :safety) {
            WatchUi.pushView(new InfoView(BleUi.str(Rez.Strings.BtSafety), BleUi.str(Rez.Strings.BtSafetyBody), false),
                new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :check || id == :setup) {
            var v = new BleSetupView(id == :check);
            WatchUi.pushView(v, new BleSetupDelegate(v), WatchUi.SLIDE_LEFT);
        } else if (id == :debug) {
            var dv = new BleDebugView();
            WatchUi.pushView(dv, new BleDebugDelegate(dv), WatchUi.SLIDE_LEFT);
        } else if (id == :scan) {
            WatchUi.pushView(new BleScanView(), new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :forget) {
            WatchUi.pushView(new WatchUi.Confirmation(BleUi.str(Rez.Strings.BtRemoveAsk)), new BleForgetDelegate(), WatchUi.SLIDE_LEFT);
        }
    }
}

// A deferred "lock/unlock over Bluetooth" for the hold-to-confirm screen.
class BleAction {
    private var _action as Symbol;
    function initialize(action as Symbol) {
        _action = action;
    }
    function go() as Void {
        BleUi.run(_action);
    }
}

class BleForgetDelegate extends WatchUi.ConfirmationDelegate {
    function initialize() {
        ConfirmationDelegate.initialize();
    }

    function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            BleKeyStore.forget();
            // The car still lists the old key until you remove it there.
            WatchUi.switchToView(new InfoView(BleUi.str(Rez.Strings.BtRemoved), BleUi.str(Rez.Strings.BtRemovedBody), false),
                new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
            return true;
        }
        return false;
    }
}

// Title + wrapped text (with a "no phone" icon if asked). BACK closes it.
class InfoView extends WatchUi.View {
    private var _title as String;
    private var _body as String;
    private var _phoneIcon as Boolean;

    function initialize(title as String, body as String, phoneIcon as Boolean) {
        View.initialize();
        _title = title;
        _body = body;
        _phoneIcon = phoneIcon;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        if (_phoneIcon) {
            Draw.bigPhone(dc, w / 2, (h * 0.24).toNumber(), true);
        }
        dc.setColor(_phoneIcon ? Graphics.COLOR_ORANGE : Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, _phoneIcon ? h * 0.44 : h * 0.2, Graphics.FONT_SMALL, _title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        Draw.wrapped(dc, _body, Graphics.FONT_XTINY, (_phoneIcon ? h * 0.66 : h * 0.55).toNumber(), (w * 0.72).toNumber(), Graphics.COLOR_WHITE);
    }
}

// Runs one Bluetooth lock/unlock and reports on a ProgressView.
class BleRunner {

    private var _action as Symbol;
    private var _view as ProgressView;
    private var _sent as Boolean = false;  // the command went out (it may have happened)
    private var _logAt as Number = 0;      // its log entry's time (to mark that exact one confirmed)
    private var _key as BleKey or Null = null;
    private var _timer as Later or Null = null;
    private var _cancelled as Boolean = false;

    function initialize(action as Symbol, view as ProgressView) {
        _action = action;
        _view = view;
    }

    function start() as Void {
        var k = bleKey();
        if (k == null) {
            onDone(false, "no_vin");
            return;
        }
        _key = k;
        // keep 0: the app closes after a success, so hang up when done.
        (k as BleKey).run(_action, method(:onStep), method(:onDone), 0);
    }

    function onStep(step as Symbol) as Void {
        if (step == :sent) {
            // The command is on its way: from now on the car may do it, whatever
            // happens next. Logged now, so even an unconfirmed unlock is reported.
            _sent = true;
            _logAt = BleLog.add(_action, "sent");
        }
        if (!_cancelled) {
            _view.setStep(step == :finding ? ProgressView.STEP_FINDING : ProgressView.STEP_TALKING, null);
        }
    }

    function onDone(ok as Boolean, code as String) as Void {
        _key = null;
        if (_cancelled) {
            return;
        }
        if (ok) {
            Cache.setLocked(_action == :lock); // the car confirmed it (signed reply)
            BleLog.markOk(_logAt, _action);    // reported to your server when the phone is back
        } else if (_sent && !BleUi.signedRefusal(code)) {
            // Sent, but no signed answer. It may or may not have happened: say so.
            // (A refusal the car SIGNED is shown as it is: it didn't happen.)
            code = "unconfirmed";
        }
        if (!ok) {
            _view.setFailure(BleUi.hint(code), false);
        }
        _view.setStep(ok ? ProgressView.STEP_DONE : ProgressView.STEP_FAILED, ok ? null : BleUi.error(code));
        Commands.vibe(ok);
        if (ok) {
            // Done: you're about to drive or run, so close the app (saves battery).
            _timer = new Later();
            (_timer as Later).start(method(:close), 1500, false);
        }
    }

    function close() as Void {
        _timer = null;
        if (!_cancelled) {
            _cancelled = true;
            System.exit();
        }
    }

    // BACK: hang up. (A command already sent may still have happened.)
    function cancel() as Void {
        _cancelled = true;
        if (_timer != null) {
            (_timer as Later).stop();
            _timer = null;
        }
        if (_key != null) {
            (_key as BleKey).cancel();
        }
        _view.stopSpinner();
    }
}

// Guided setup, done once, sitting in the car with the key card:
//   1. START: the watch asks the car to add its key.
//   2. Tap the key card on the console, then confirm on the car's screen.
//   3. START: the watch checks the car now knows its key.
// checkOnly = just step 3 (the "Check key" menu item).
class BleSetupView extends WatchUi.View {

    // States
    static const INTRO = 0;
    static const WORKING = 1;
    static const TAP = 2;
    static const READY = 3;
    static const FAILED = 4;

    var state as Number = INTRO;
    private var _checkOnly as Boolean;
    private var _note as String = "";
    private var _key as BleKey or Null = null;
    private var _nextIsCheck as Boolean = false;

    function initialize(checkOnly as Boolean) {
        View.initialize();
        _checkOnly = checkOnly;
        _nextIsCheck = checkOnly;
    }

    // No onHide() cancel: the watch's own "open connection? Continue" prompt
    // covers this screen while connecting, and cancelling then killed every
    // setup (seen at the car). BACK cancels (BleSetupDelegate), and leaving
    // the app hangs up (TeslaRemoteApp.onStop).

    function cancel() as Void {
        if (_key != null) {
            var k = _key as BleKey;
            _key = null;
            k.cancel();
        }
    }

    // START: do the next step (or retry the one that failed).
    function next() as Void {
        if (state == WORKING || state == READY) {
            return;
        }
        var k = bleKey();
        if (k == null) {
            fail(BleUi.str(Rez.Strings.BtErrNoVin));
            return;
        }
        state = WORKING;
        _note = BleUi.str(Rez.Strings.BtFinding);
        WatchUi.requestUpdate();
        _key = k; // set first: onDone can come back at once (e.g. "busy")
        if (!_nextIsCheck) {
            BleKeyStore.clearCarPin(); // in the car with the key card: learn the car's key afresh
        }
        (k as BleKey).run(_nextIsCheck ? :check : :addKey, method(:onStep), method(:onDone), 0);
    }

    function onStep(step as Symbol) as Void {
        _note = BleUi.str(step == :finding ? Rez.Strings.BtFinding : Rez.Strings.Talking);
        WatchUi.requestUpdate();
    }

    function onDone(ok as Boolean, code as String) as Void {
        if (_key == null) {
            return; // cancelled
        }
        _key = null;
        if (!_nextIsCheck) {
            if (ok) {
                state = TAP; // request delivered: now the key card
                _nextIsCheck = true;
                Commands.vibe(true);
                WatchUi.requestUpdate();
            } else {
                fail(BleUi.error(code));
            }
            return;
        }
        if (ok) {
            state = READY;
            Commands.vibe(true);
            WatchUi.requestUpdate();
        } else if (code.equals("not_paired")) {
            // The car doesn't know the key (yet): offer the full setup again.
            _nextIsCheck = false;
            fail(BleUi.str(_checkOnly ? Rez.Strings.BtErrNotPaired : Rez.Strings.BtNotAddedYet));
        } else {
            fail(BleUi.error(code));
        }
    }

    private function fail(msg as String) as Void {
        state = FAILED;
        _note = msg;
        Commands.vibe(false);
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.17, Graphics.FONT_SMALL, BleUi.str(Rez.Strings.BtKey), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var body = "";
        var hint = "";
        if (state == INTRO) {
            body = BleUi.str(_checkOnly ? Rez.Strings.BtCheckIntro : Rez.Strings.BtIntro);
            hint = BleUi.str(Rez.Strings.BtStartHint);
        } else if (state == WORKING) {
            body = _note;
            hint = BleUi.str(Rez.Strings.BtFindingSub);
        } else if (state == TAP) {
            body = BleUi.str(Rez.Strings.BtTapCard);
            hint = BleUi.str(Rez.Strings.BtTapHint);
        } else if (state == READY) {
            Draw.checkMark(dc, cx, (h * 0.4).toNumber(), 34);
            body = BleUi.str(Rez.Strings.BtAllSet);
            hint = BleUi.str(Rez.Strings.BtDoneHint);
        } else {
            Draw.cross(dc, cx, (h * 0.33).toNumber(), 24);
            body = _note;
            hint = BleUi.str(Rez.Strings.SetupRetry);
        }
        var bodyY = state == READY ? h * 0.6 : (state == FAILED ? h * 0.52 : h * 0.45);
        Draw.wrapped(dc, body, Graphics.FONT_XTINY, bodyY.toNumber(), (w * 0.74).toNumber(), Graphics.COLOR_WHITE);
        var fitted = Graphics.fitTextToArea(hint, Graphics.FONT_XTINY, (w * 0.62).toNumber(), (h * 0.14).toNumber(), true);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.82, Graphics.FONT_XTINY, fitted, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class BleSetupDelegate extends WatchUi.BehaviorDelegate {
    private var _view as BleSetupView;

    function initialize(view as BleSetupView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onSelect() as Boolean {
        _view.next();
        return true;
    }

    function onBack() as Boolean {
        _view.cancel();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }
}
