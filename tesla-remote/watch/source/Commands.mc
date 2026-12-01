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
