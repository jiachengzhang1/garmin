import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// Phone edition only: sending a command through the phone to your server.
// The server answers at once with a job id and does the slow part (waking
// the car) in the background. We check the job every 2 s and show
// plain-language steps: Sending → Waking car → Talking to car → Done.
typedef DoneCallback as Method(ok as Boolean) as Void;
// The phone way didn't reach the car: may another way (Bluetooth) take over?
// stage = Lock.NOT_SENT / MAYBE_SENT / JOB_ENDED (see Lock.phoneMayHandOver).
typedef HandOver as Method(title as String, hint as String or Null, phone as Boolean, stage as Number) as Boolean;

// (The rest of module Commands, shared by both editions, is in source/Commands.mc.)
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
