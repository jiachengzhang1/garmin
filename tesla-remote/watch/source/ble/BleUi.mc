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

    // Lock or unlock over Bluetooth only (the Bluetooth key menu), on the
    // usual progress screen. (Callers do the unlock safety checks first.)
    // The home button uses Lock.run, which picks phone or Bluetooth itself.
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

    // below = how many menus sit between home and this one (Actions = 1).
    // After the key is set up, checked or removed, the screens close back to
    // home (which shows the new state), not to these menus: they were built
    // before the change and would still say "Set up".
    function openMenu(below as Number) as Void {
        var m = new WatchUi.Menu2({ :title => str(Rez.Strings.BtKey) });
        if (BleKeyStore.ready()) {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.PressToLock), null, :lock, null));
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.PressToUnlock), Settings.holdToUnlock() ? str(Rez.Strings.HoldToConfirm) : null, :unlock, null));
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtCheck), str(Rez.Strings.BtReady), :check, null));
        } else {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtSetUp), str(Rez.Strings.BtSetUpSub), :setup, null));
        }
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtSafety), null, :safety, null));
        if (Edition.DEBUG) { // (not in the public app)
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtScan), str(Rez.Strings.BtScanSub), :scan, null));
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtDebug), str(Rez.Strings.BtDebugSub), :debug, null));
        }
        if (TeslaKey.exists()) {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtRemove), str(Rez.Strings.BtRemoveSub), :forget, null));
        }
        WatchUi.pushView(m, new BleMenuDelegate(below), WatchUi.SLIDE_UP);
    }

    // Close n screens at once, back towards home.
    function popViews(n as Number) as Void {
        for (var i = 0; i < n; i++) {
            WatchUi.popView(i == 0 ? WatchUi.SLIDE_RIGHT : WatchUi.SLIDE_IMMEDIATE);
        }
    }
}

// BACK closes this screen and the n-1 below it (back to home).
class PopDelegate extends WatchUi.BehaviorDelegate {
    private var _n as Number;
    function initialize(n as Number) {
        BehaviorDelegate.initialize();
        _n = n;
    }
    function onBack() as Boolean {
        BleUi.popViews(_n);
        return true;
    }
    function onSelect() as Boolean {
        return onBack();
    }
}

class BleMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _below as Number;

    function initialize(below as Number) {
        Menu2InputDelegate.initialize();
        _below = below;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :lock || id == :unlock) {
            BleUi.pick(id as Symbol, item);
        } else if (id == :safety) {
            WatchUi.pushView(new InfoView(BleUi.str(Rez.Strings.BtSafety), BleUi.str(Rez.Strings.BtSafetyBody), false),
                new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :check || id == :setup) {
            var v = new BleSetupView(id == :check, _below + 2); // done: close setup + this menu + those below
            WatchUi.pushView(v, new BleSetupDelegate(v), WatchUi.SLIDE_LEFT);
        } else if (id == :debug) {
            var dv = new BleDebugView();
            WatchUi.pushView(dv, new BleDebugDelegate(dv), WatchUi.SLIDE_LEFT);
        } else if (id == :scan) {
            WatchUi.pushView(new BleScanView(), new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :forget) {
            WatchUi.pushView(new WatchUi.Confirmation(BleUi.str(Rez.Strings.BtRemoveAsk)), new BleForgetDelegate(_below + 1), WatchUi.SLIDE_LEFT);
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
    private var _menus as Number;  // menus to close (they still list the old key)
    private var _later as Later or Null = null;

    function initialize(menus as Number) {
        ConfirmationDelegate.initialize();
        _menus = menus;
    }

    function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            BleKeyStore.forget();
            // Once the question has closed itself: close the menus, then say
            // the car still lists the old key until you remove it there.
            _later = new Later();
            (_later as Later).start(method(:showRemoved), 50, false);
        }
        return true;
    }

    function showRemoved() as Void {
        _later = null;
        BleUi.popViews(_menus);
        WatchUi.pushView(new InfoView(BleUi.str(Rez.Strings.BtRemoved), BleUi.str(Rez.Strings.BtRemovedBody), false),
            new PopDelegate(1), WatchUi.SLIDE_LEFT);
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
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var room = dc.getHeight() - Screen.top();
        if (room < Screen.COMPACT) {
            // Small space: a one-line title, and the rest of the screen for the text.
            var mid = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
            dc.setColor(Screen.c(_phoneIcon ? Graphics.COLOR_ORANGE : Graphics.COLOR_BLUE), Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, Screen.y(dc, Screen.top() == 0 ? 0.13 : 0.08), Graphics.FONT_XTINY, _title, mid);
            dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, Screen.y(dc, 0.57), Graphics.FONT_XTINY,
                Screen.fit(dc, _body, Graphics.FONT_XTINY, (w * 0.94).toNumber(), (room * 0.86).toNumber()), mid);
            return;
        }
        if (_phoneIcon) {
            Draw.bigPhone(dc, w / 2, Screen.y(dc, 0.24), true);
        }
        dc.setColor(Screen.c(_phoneIcon ? Graphics.COLOR_ORANGE : Graphics.COLOR_BLUE), Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, Screen.y(dc, _phoneIcon ? 0.44 : 0.2), Graphics.FONT_SMALL, _title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var bodyH = (dc.getHeight() * (_phoneIcon ? 0.3 : 0.48)).toNumber();
        dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, Screen.y(dc, _phoneIcon ? 0.68 : 0.58), Graphics.FONT_XTINY,
            Screen.fit(dc, _body, Graphics.FONT_XTINY, (w * 0.76).toNumber(), bodyH), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

typedef BleHandOver as Method(code as String) as Boolean;

// Runs one Bluetooth lock/unlock and reports on a ProgressView.
class BleRunner {

    private var _action as Symbol;
    private var _view as ProgressView;
    private var _sent as Boolean = false;  // the command went out (it may have happened)
    private var _logAt as Number = 0;      // its log entry's time (to mark that exact one confirmed)
    private var _key as BleKey or Null = null;
    private var _timer as Later or Null = null;
    private var _cancelled as Boolean = false;
    private var _closeWaits as Number = 0;
    // Optional: asked when Bluetooth failed before anything was sent (the car
    // can't have acted), e.g. car not in range: may the phone take over?
    var handOver as BleHandOver or Null = null;

    function initialize(action as Symbol, view as ProgressView) {
        _action = action;
        _view = view;
    }

    function start() as Void {
        _view.setRoute(:ble);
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
            if (Edition.PHONE) { // (the public app keeps no history: nothing to report it to)
                _logAt = BleLog.add(_action, "sent");
            }
        }
        if (!_cancelled) {
            _view.setStep(step == :finding ? ProgressView.STEP_FINDING : ProgressView.STEP_TALKING, null);
        }
    }

    function onDone(ok as Boolean, code as String) as Void {
        _key = null;
        debugUploader().flush();
        if (_cancelled) {
            return;
        }
        if (!ok && !_sent && !code.equals("cancelled") && handOver != null &&
            (handOver as BleHandOver).invoke(code)) {
            _cancelled = true; // the phone took over
            return;
        }
        if (ok) {
            Cache.setLocked(_action == :lock, true); // the car confirmed it (signed reply)
            BleKeyStore.autoReadOk();
            if (Edition.PHONE) {
                BleLog.markOk(_logAt, _action);    // reported to your server when the phone is back
            }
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
            // Phone here: report it to your server right away (the unlock
            // email), not on some later app open.
            if (System.getDeviceSettings().phoneConnected) {
                bleLogSender().flush();
            }
            // Done: you're about to drive or run, so close the app (saves battery).
            _timer = new Later();
            (_timer as Later).start(method(:close), 1500, false);
        }
    }

    // Closes the app, after the report has gone out (6 s at most more).
    function close() as Void {
        _timer = null;
        if (_cancelled) {
            return;
        }
        if (bleLogSender().isSending() && _closeWaits < 12) {
            _closeWaits++;
            _timer = new Later();
            (_timer as Later).start(method(:close), 500, false);
            return;
        }
        _cancelled = true;
        System.exit();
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

    const HOME_AFTER_MS = 4000; // all set: back to home by itself after this

    var state as Number = INTRO;
    private var _checkOnly as Boolean;
    private var _note as String = "";
    private var _key as BleKey or Null = null;
    private var _nextIsCheck as Boolean = false;
    private var _closeOnDone as Number;   // screens to close when done (this one + the menus below it)
    private var _homeTimer as Later or Null = null;
    private var _showing as Boolean = false;

    function initialize(checkOnly as Boolean, closeOnDone as Number) {
        View.initialize();
        _checkOnly = checkOnly;
        _nextIsCheck = checkOnly;
        _closeOnDone = closeOnDone;
    }

    // No onHide() cancel: the watch's own "open connection? Continue" prompt
    // covers this screen while connecting, and cancelling then killed every
    // setup (seen at the car). BACK cancels (BleSetupDelegate), and leaving
    // the app hangs up (TeslaRemoteApp.onStop).

    function cancel() as Void {
        if (_homeTimer != null) {
            (_homeTimer as Later).stop();
            _homeTimer = null;
        }
        if (_key != null) {
            var k = _key as BleKey;
            _key = null;
            k.cancel();
        }
    }

    // BACK, START or a few seconds after "all set". Once it worked, close back
    // to home: the menus below were built before and still say "Set up".
    function leave() as Void {
        var done = state == READY;
        cancel();
        if (done) {
            gHomeNote = BleUi.str(Rez.Strings.BtKeyReady);
            BleUi.popViews(_closeOnDone);
        } else {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
    }

    function goHome() as Void {
        _homeTimer = null;
        if (state == READY && _showing) {
            leave();
        }
    }

    function onShow() as Void {
        _showing = true;
    }

    // (No cancel here: see above.)
    function onHide() as Void {
        _showing = false;
    }

    // START: do the next step (or retry the one that failed).
    function next() as Void {
        if (state == READY) {
            leave();
            return;
        }
        if (state == WORKING) {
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
        debugUploader().flush();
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
            BleKeyStore.autoReadOk();
            Commands.vibe(true);
            WatchUi.requestUpdate();
            _homeTimer = new Later();
            (_homeTimer as Later).start(method(:goHome), HOME_AFTER_MS, false);
        } else if (code.equals("not_paired")) {
            // The car doesn't know the key (yet): offer the full setup again.
            _nextIsCheck = false;
            fail(BleUi.str(_checkOnly ? Rez.Strings.BtErrNotPaired : Rez.Strings.BtNotAddedYet));
        } else {
            var extra = Edition.setupHint(code);
            fail(extra == null ? BleUi.error(code) : BleUi.error(code) + " " + (extra as String));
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
        // Small space (e.g. Instinct, below its sub-screen): no title or icon,
        // so the instructions get the room and are never cut short.
        var compact = h - Screen.top() < Screen.COMPACT;
        if (!compact) {
            dc.setColor(Screen.c(Graphics.COLOR_BLUE), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, Screen.y(dc, 0.17), Graphics.FONT_SMALL, BleUi.str(Rez.Strings.BtKey), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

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
            if (!compact) {
                Draw.checkMark(dc, cx, Screen.y(dc, 0.4), Screen.px(dc, 34));
            }
            body = BleUi.str(Rez.Strings.BtAllSet);
            hint = BleUi.str(Rez.Strings.BtDoneHint);
        } else {
            if (!compact) {
                Draw.cross(dc, cx, Screen.y(dc, 0.33), Screen.px(dc, 24));
            }
            body = _note;
            hint = BleUi.str(Rez.Strings.SetupRetry);
        }
        var room = h - Screen.top();
        if (compact) {
            var b = Screen.fit(dc, body, Graphics.FONT_XTINY, (w * 0.92).toNumber(), (room * 0.66).toNumber());
            dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, Screen.y(dc, 0.36), Graphics.FONT_XTINY, b, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var bodyY = Screen.y(dc, state == READY ? 0.6 : (state == FAILED ? 0.52 : 0.45));
            Draw.wrapped(dc, body, Graphics.FONT_XTINY, bodyY.toNumber(), (w * 0.74).toNumber(), Graphics.COLOR_WHITE);
        }
        var fitted = Screen.fit(dc, hint, Graphics.FONT_XTINY, (w * (compact ? 0.8 : 0.62)).toNumber(), (room * (compact ? 0.3 : 0.14)).toNumber());
        dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, Screen.y(dc, compact ? 0.84 : 0.82), Graphics.FONT_XTINY, fitted, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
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
        _view.leave();
        return true;
    }
}
