import Toybox.Activity;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Shared by both editions: the progress screen, buzzes, and the unlock
// safety checks. (Sending through the phone is in source-phone/CommandRunner.mc.)

var gStatusStale as Boolean = false;
var gHomeNote as String or Null = null; // good news to show when home is back on screen

module Commands {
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
        if (!Edition.unlockAllowed()) {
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
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        if (h - Screen.top() < Screen.COMPACT) {
            drawCompact(dc);
            return;
        }

        dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, Screen.y(dc, 0.2), Graphics.FONT_SMALL, _title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (_route != null) {
            var ble = _route == :ble;
            Draw.route(dc, cx, Screen.y(dc, 0.29), WatchUi.loadResource(ble ? Rez.Strings.ViaBt : Rez.Strings.ViaPhone) as String,
                ble, ble ? Graphics.COLOR_BLUE : Graphics.COLOR_WHITE);
        }

        if (_step == STEP_DONE) {
            Draw.checkMark(dc, cx, Screen.y(dc, 0.48), Screen.px(dc, 40));
            dc.setColor(Screen.c(Graphics.COLOR_GREEN), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, Screen.y(dc, 0.7), Graphics.FONT_MEDIUM, WatchUi.loadResource(Rez.Strings.Done) as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }
        if (_step == STEP_FAILED) {
            // Icon (phone or ✗), the problem, then what to do about it.
            if (_phoneIcon) {
                Draw.bigPhone(dc, cx, Screen.y(dc, 0.4), true);
            } else {
                Draw.cross(dc, cx, Screen.y(dc, 0.4), Screen.px(dc, 26));
            }
            dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
            // Up to two lines for the problem.
            var title = Screen.fit(dc, _msg != null ? _msg as String : "", Graphics.FONT_SMALL, (w * 0.8).toNumber(),
                (dc.getFontHeight(Graphics.FONT_SMALL) * 2.3).toNumber());
            dc.drawText(cx, Screen.y(dc, 0.59), Graphics.FONT_SMALL, title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            if (_hint != null) {
                var hint = Screen.fit(dc, _hint as String, Graphics.FONT_XTINY, (w * 0.66).toNumber(), (h * 0.17).toNumber());
                dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, Screen.y(dc, 0.79), Graphics.FONT_XTINY, hint, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
            return;
        }

        // Spinner arc while working.
        dc.setPenWidth(Screen.px(dc, 10) < 3 ? 3 : Screen.px(dc, 10));
        dc.setColor(Screen.c(Graphics.COLOR_BLUE), Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, Screen.y(dc, 0.47), Screen.px(dc, 60), Graphics.ARC_CLOCKWISE, 90 - _angle, 90 - _angle - 90);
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
        dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, Screen.y(dc, 0.72), Graphics.FONT_SMALL, WatchUi.loadResource(text) as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var sub = _note != null ? _note as String : WatchUi.loadResource(subId) as String;
        dc.setColor(Screen.c(_note != null ? Graphics.COLOR_ORANGE : Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
        var fitted = Screen.fit(dc, sub, Graphics.FONT_XTINY, (w * 0.7).toNumber(), (h * 0.1).toNumber());
        dc.drawText(cx, Screen.y(dc, 0.82), Graphics.FONT_XTINY, fitted, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
    // Small space (e.g. Instinct, below its sub-screen): one header line
    // (the way's icon + title), then a small spinner, check or problem, all in
    // the small font, so nothing overlaps or gets cut.
    private function drawCompact(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var cx = w / 2;
        var room = dc.getHeight() - Screen.top();
        var f = Graphics.FONT_XTINY;
        var mid = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var headY = Screen.y(dc, Screen.top() == 0 ? 0.13 : 0.08); // (round screens are narrow at the top)
        if (_route != null) {
            Draw.route(dc, cx, headY, _title, _route == :ble, Graphics.COLOR_LT_GRAY);
        } else {
            dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, headY, f, _title, mid);
        }
        if (_step == STEP_DONE) {
            Draw.checkMark(dc, cx, Screen.y(dc, 0.42), (room * 0.13).toNumber());
            dc.setColor(Screen.c(Graphics.COLOR_GREEN), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, Screen.y(dc, 0.8), Graphics.FONT_SMALL, WatchUi.loadResource(Rez.Strings.Done) as String, mid);
            return;
        }
        if (_step == STEP_FAILED) {
            dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
            // Two lines each for the problem and what to do.
            var two = (dc.getFontHeight(f) * 2.3).toNumber(); // (two lines need a little more than 2 font heights)
            // (Round screens are narrow near the top: start lower and narrower there.)
            var round = Screen.top() == 0;
            var yMsg = Screen.y(dc, round ? 0.22 : 0.13) + two / 2;
            dc.drawText(cx, yMsg, f, Screen.fit(dc, _msg != null ? _msg as String : "", f, (w * (round ? 0.8 : 0.92)).toNumber(), two), mid);
            if (_hint != null) {
                dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, yMsg + two + 2, f, Screen.fit(dc, _hint as String, f, (w * 0.88).toNumber(), two), mid);
            }
            return;
        }
        dc.setPenWidth(3);
        dc.setColor(Screen.c(Graphics.COLOR_BLUE), Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, Screen.y(dc, 0.38), (room * 0.15).toNumber(), Graphics.ARC_CLOCKWISE, 90 - _angle, 90 - _angle - 90);
        dc.setPenWidth(1);
        var text = _step == STEP_WAKING ? Rez.Strings.Waking : (_step == STEP_TALKING ? Rez.Strings.Talking :
            (_step == STEP_FINDING ? Rez.Strings.BtFinding : Rez.Strings.Sending));
        dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, Screen.y(dc, 0.68), f, WatchUi.loadResource(text) as String, mid);
        // A note (orange), else the step's own hint where it matters: while
        // finding the car, "Watch asks? Choose Continue".
        var sub = _note;
        if (sub == null && (_step == STEP_FINDING || _step == STEP_WAKING)) {
            sub = WatchUi.loadResource(_step == STEP_FINDING ? Rez.Strings.BtFindingSub : Rez.Strings.WakingSub) as String;
        }
        if (sub != null) {
            dc.setColor(Screen.c(_note != null ? Graphics.COLOR_ORANGE : Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, Screen.y(dc, 0.88), f, Screen.fit(dc, sub as String, f, (w * 0.85).toNumber(), (room * 0.2).toNumber()), mid);
        }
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
