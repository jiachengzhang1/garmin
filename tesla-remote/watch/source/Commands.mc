import Toybox.Activity;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// Sending a command: the server answers at once with a job id and does the
// slow part (waking the car) in the background. We check the job every 2 s and
// show plain-language steps: Sending → Waking car → Talking to car → Done.
typedef DoneCallback as Method(ok as Boolean) as Void;
// The phone way didn't reach the car: may another way (Bluetooth) take over?
// stage = Lock.NOT_SENT / MAYBE_SENT / JOB_ENDED (see Lock.phoneMayHandOver).
typedef HandOver as Method(title as String, hint as String or Null, phone as Boolean, stage as Number) as Boolean;

var gStatusStale as Boolean = false;

module Commands {

    // onDone (optional) hears whether it worked, e.g. to flip a menu toggle back.
    function run(payload as String, title as String) as Void {
        runThen(payload, title, null);
    }

    function runThen(payload as String, title as String, onDone as DoneCallback or Null) as Void {
        var view = new ProgressView(title);
        var runner = new CommandRunner(payload, view, onDone);
        WatchUi.pushView(view, new ProgressDelegate(runner.method(:cancel)), WatchUi.SLIDE_UP);
        runner.start();
    }

    // True once after a command ended without a fresh status (failed, or you
    // closed the progress screen early): the home screen should refresh.
    function consumeStale() as Boolean {
        var s = gStatusStale;
        gStatusStale = false;
        return s;
    }

    // Safety checks before any unlock (phone or Bluetooth). Returns an error
    // message, or null if unlocking is allowed.
    function unlockBlocked() as String or Null {
        if (!Settings.canUnlock()) {
            return WatchUi.loadResource(Rez.Strings.ErrDisabled) as String;
        }
        if (Settings.wristCheck()) {
            var info = Activity.getActivityInfo();
            if (info == null || info.currentHeartRate == null) {
                return WatchUi.loadResource(Rez.Strings.OffWrist) as String;
            }
        }
        return null;
    }

    function vibe(ok as Boolean) as Void {
        if (!(Attention has :vibrate)) {
            return;
        }
        if (ok) {
            Attention.vibrate([new Attention.VibeProfile(60, 150)]);
        } else {
            Attention.vibrate([new Attention.VibeProfile(80, 150), new Attention.VibeProfile(0, 120), new Attention.VibeProfile(80, 150)]);
        }
    }
}

class CommandRunner {

    const POLL_MS = 2000;
    const GIVE_UP_SEC = 120; // server always answers within ~105 s
    const ACCEPT_WAIT_MS = 12000; // with a hand-over: the phone's this slow, it isn't really there

    // Optional: asked before showing a failure that means "never reached the car".
    var handOver as HandOver or Null = null;
    private var _acceptTimer as Later or Null = null;
    private var _acceptCb as ApiCallback or Null = null; // the exact callback we queued with (to find/drop it)

    private var _payload as String;
    private var _view as ProgressView;
    private var _job as String or Null = null;
    private var _timer as Later or Null = null;
    private var _started as Number = 0;
    private var _cancelled as Boolean = false;
    private var _finished as Boolean = false;
    private var _onDone as DoneCallback or Null;
    private var _phoneLost as Boolean = false;

    function initialize(payload as String, view as ProgressView, onDone as DoneCallback or Null) {
        _payload = payload;
        _view = view;
        _onDone = onDone;
    }

    function start() as Void {
        _started = Time.now().value();
        _view.setRoute(:phone);
        _view.setStep(ProgressView.STEP_SENDING, null);
        if (handOver != null) {
            _acceptTimer = new Later();
            (_acceptTimer as Later).start(method(:onAcceptSlow), ACCEPT_WAIT_MS, false);
        }
        _acceptCb = method(:onAccepted);
        getApi().sendCommand(_payload, _acceptCb as ApiCallback);
    }

    // Connected to the phone "on paper", but no answer: hand over rather than
    // wait for Garmin's own timeout. (If the request does get through later,
    // the server runs it too: lock/unlock are safe to repeat.)
    function onAcceptSlow() as Void {
        _acceptTimer = null;
        if (_cancelled || _finished || _job != null) {
            return;
        }
        // Still waiting behind another request = certainly never sent.
        var queued = _acceptCb != null && getApi().isQueued(_acceptCb as ApiCallback);
        tryHandOver(WatchUi.loadResource(Rez.Strings.ErrPhoneSilent) as String,
            WatchUi.loadResource(Rez.Strings.HintPhoneSilent) as String, true, queued ? Lock.NOT_SENT : Lock.MAYBE_SENT);
    }

    function onAccepted(code as Number, data as Dictionary or Null) as Void {
        stopAcceptTimer();
        if (_cancelled) {
            return;
        }
        if (code == 202 && data != null && data["job"] instanceof String) {
            _job = data["job"] as String;
            schedule();
        } else if (!Errors.neverReached(code) ||
                   !tryHandOver(Errors.http(code, data), Errors.hint(code, data), Errors.isPhone(code),
                       Errors.neverSent(code) ? Lock.NOT_SENT : Lock.MAYBE_SENT)) {
            fail(Errors.http(code, data), Errors.hint(code, data), Errors.isPhone(code));
        }
    }

    // True if another way took over: this runner then stops quietly.
    private function tryHandOver(title as String, hint as String or Null, phone as Boolean, stage as Number) as Boolean {
        if (handOver == null || !(handOver as HandOver).invoke(title, hint, phone, stage)) {
            return false;
        }
        dropMine(); // still waiting behind another request: never send it late
        stopTimer();
        stopAcceptTimer();
        _cancelled = true;
        _finished = true;
        gStatusStale = true;
        return true;
    }

    // Our request, if it's still waiting its turn, never goes out.
    private function dropMine() as Void {
        if (_acceptCb != null && _job == null) {
            getApi().dropQueued(_acceptCb as ApiCallback);
        }
    }

    private function stopAcceptTimer() as Void {
        if (_acceptTimer != null) {
            (_acceptTimer as Later).stop();
            _acceptTimer = null;
        }
    }

    function schedule() as Void {
        _timer = new Later();
        (_timer as Later).start(method(:poll), POLL_MS, false);
    }

    function poll() as Void {
        _timer = null;
        if (_cancelled || _job == null) {
            return;
        }
        if (Time.now().value() - _started > GIVE_UP_SEC) {
            var lost = _phoneLost && !System.getDeviceSettings().phoneConnected;
            var t = WatchUi.loadResource(lost ? Rez.Strings.ErrLostPhone : Rez.Strings.ErrGaveUp) as String;
            var h = WatchUi.loadResource(lost ? Rez.Strings.HintLostPhone : Rez.Strings.HintGaveUp) as String;
            if (!tryHandOver(t, h, lost, Lock.MAYBE_SENT)) { // the job may still run on the server
                fail(t, h, lost);
            }
            return;
        }
        getApi().getJob(_job as String, method(:onJob));
    }

    function onJob(code as Number, data as Dictionary or Null) as Void {
        if (_cancelled) {
            return;
        }
        if (code != 200 || data == null) {
            // A hiccup between watch and phone: keep trying until the deadline.
            // The command itself is already with the server.
            if (Errors.isPhone(code)) {
                _phoneLost = true;
                _view.setNote(WatchUi.loadResource(Rez.Strings.NotePhoneLost) as String);
            } else {
                _view.setNote(Errors.http(code, data));
            }
            schedule();
            return;
        }
        _phoneLost = false;
        _view.setNote(null);
        var s = data["s"] instanceof String ? data["s"] as String : "";
        if (s.equals("done")) {
            if (data["st"] instanceof Dictionary) {
                Cache.save(data["st"] as Dictionary);
            }
            finish(true, null);
        } else if (s.equals("failed")) {
            var e = data["e"] instanceof String ? data["e"] as String : "";
            if (!Errors.jobCanHandOver(e) || !tryHandOver(Errors.job(e), Errors.jobHint(e), false, Lock.JOB_ENDED)) {
                fail(Errors.job(e), Errors.jobHint(e), false);
            }
        } else {
            _view.setStep(s.equals("waking") ? ProgressView.STEP_WAKING : (s.equals("sending") ? ProgressView.STEP_TALKING : ProgressView.STEP_SENDING), null);
            schedule();
        }
    }

    function fail(title as String, hint as String or Null, phone as Boolean) as Void {
        _view.setFailure(hint, phone);
        finish(false, title);
    }

    function finish(ok as Boolean, msg as String or Null) as Void {
        stopTimer();
        _finished = true;
        if (!ok) {
            gStatusStale = true;
        }
        if (_onDone != null) {
            (_onDone as DoneCallback).invoke(ok);
        }
        _view.setStep(ok ? ProgressView.STEP_DONE : ProgressView.STEP_FAILED, msg);
        Commands.vibe(ok);
        if (ok) {
            _timer = new Later();
            (_timer as Later).start(method(:close), 1200, false);
        }
    }

    function close() as Void {
        _timer = null;
        if (!_cancelled) {
            _cancelled = true;
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }

    // BACK: stop watching. The command itself still finishes on the server.
    function cancel() as Void {
        if (!_finished) {
            gStatusStale = true; // it may still complete on the server
        }
        _cancelled = true;
        stopTimer();
        stopAcceptTimer();
        dropMine(); // BACK before it was even sent: never send it later
        _view.stopSpinner();
    }

    private function stopTimer() as Void {
        if (_timer != null) {
            (_timer as Later).stop();
            _timer = null;
        }
    }
}

class ProgressView extends WatchUi.View {

    // Working steps come before STEP_DONE (the spinner runs while step < DONE).
    static const STEP_SENDING = 0;
    static const STEP_WAKING = 1;
    static const STEP_TALKING = 2;
    static const STEP_FINDING = 3;   // Bluetooth: looking for the car
    static const STEP_DONE = 4;
    static const STEP_FAILED = 5;

    private var _title as String;
    private var _step as Number = STEP_SENDING;
    private var _msg as String or Null = null;
    private var _note as String or Null = null;
    private var _hint as String or Null = null;   // failure: what to do about it
    private var _route as Symbol or Null = null;  // :phone or :ble: which way it's going (shown under the title)
    private var _phoneIcon as Boolean = false;    // failure caused by the phone link
    private var _angle as Number = 0;
    private var _spin as Later or Null = null;

    function initialize(title as String) {
        View.initialize();
        _title = title;
    }

    function onShow() as Void {
        if (_step < STEP_DONE && _spin == null) {
            _spin = new Later();
            (_spin as Later).start(method(:spinTick), 120, true);
        }
    }

    function onHide() as Void {
        stopSpinner();
    }

    function spinTick() as Void {
        _angle = (_angle + 24) % 360;
        WatchUi.requestUpdate();
    }

    function stopSpinner() as Void {
        if (_spin != null) {
            (_spin as Later).stop();
            _spin = null;
        }
    }

    function setStep(step as Number, msg as String or Null) as Void {
        _step = step;
        _msg = msg;
        if (step >= STEP_DONE) {
            stopSpinner(); // no animation once finished: saves battery
        }
        WatchUi.requestUpdate();
    }

    // Call before setStep(STEP_FAILED, title).
    function setFailure(hint as String or Null, phone as Boolean) as Void {
        _hint = hint;
        _phoneIcon = phone;
    }

    // Which way this goes: :phone or :ble. Changes when a lock/unlock switches.
    function setRoute(route as Symbol) as Void {
        _route = route;
        WatchUi.requestUpdate();
    }

    function setNote(note as String or Null) as Void {
        _note = note;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var cy = h / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.2, Graphics.FONT_SMALL, _title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (_route != null) {
            var ble = _route == :ble;
            Draw.route(dc, cx, (h * 0.29).toNumber(), WatchUi.loadResource(ble ? Rez.Strings.ViaBt : Rez.Strings.ViaPhone) as String,
                ble, ble ? Graphics.COLOR_BLUE : Graphics.COLOR_WHITE);
        }

        if (_step == STEP_DONE) {
            Draw.checkMark(dc, cx, cy - 10, 40);
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.7, Graphics.FONT_MEDIUM, WatchUi.loadResource(Rez.Strings.Done) as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }
        if (_step == STEP_FAILED) {
            // Icon (phone or ✗), the problem, then what to do about it.
            if (_phoneIcon) {
                Draw.bigPhone(dc, cx, (h * 0.4).toNumber(), true);
            } else {
                Draw.cross(dc, cx, (h * 0.4).toNumber(), 26);
            }
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            var title = Graphics.fitTextToArea(_msg != null ? _msg as String : "", Graphics.FONT_SMALL, (w * 0.8).toNumber(), (h * 0.12).toNumber(), true);
            dc.drawText(cx, h * 0.6, Graphics.FONT_SMALL, title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            if (_hint != null) {
                var hint = Graphics.fitTextToArea(_hint as String, Graphics.FONT_XTINY, (w * 0.66).toNumber(), (h * 0.17).toNumber(), true);
                dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, h * 0.76, Graphics.FONT_XTINY, hint, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
            return;
        }

        // Spinner arc while working.
        dc.setPenWidth(10);
        dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, 60, Graphics.ARC_CLOCKWISE, 90 - _angle, 90 - _angle - 90);
        dc.setPenWidth(1);

        var text = Rez.Strings.Sending;
        var subId = Rez.Strings.BackStillRuns;
        if (_step == STEP_WAKING) {
            text = Rez.Strings.Waking;
            subId = Rez.Strings.WakingSub;
        } else if (_step == STEP_TALKING) {
            text = Rez.Strings.Talking;
        } else if (_step == STEP_FINDING) {
            text = Rez.Strings.BtFinding;
            subId = Rez.Strings.BtFindingSub;
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.72, Graphics.FONT_SMALL, WatchUi.loadResource(text) as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var sub = _note != null ? _note as String : WatchUi.loadResource(subId) as String;
        dc.setColor(_note != null ? Graphics.COLOR_ORANGE : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var fitted = Graphics.fitTextToArea(sub, Graphics.FONT_XTINY, (w * 0.7).toNumber(), (h * 0.1).toNumber(), true);
        dc.drawText(cx, h * 0.82, Graphics.FONT_XTINY, fitted, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class ProgressDelegate extends WatchUi.BehaviorDelegate {

    private var _cancel as Method() as Void;

    // cancel: the runner's "stop watching" (phone) or "hang up" (Bluetooth).
    function initialize(cancel as Method() as Void) {
        BehaviorDelegate.initialize();
        _cancel = cancel;
    }

    function onBack() as Boolean {
        _cancel.invoke();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }

    // A START release left over from a hold (or an impatient double press)
    // must not close this screen. Only BACK closes it.
    function onSelect() as Boolean {
        return true;
    }

    function onKeyReleased(evt as WatchUi.KeyEvent) as Boolean {
        return evt.getKey() == WatchUi.KEY_ENTER;
    }
}
