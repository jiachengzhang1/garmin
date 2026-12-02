import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Key edition home: the car's lock state (read over Bluetooth when you open
// the app) and ONE big button.
//   START (or tap)  = Lock, or hold to Unlock (hold can be turned off)
//   UP              = read the car's lock state again
//   DOWN / MENU     = Bluetooth key menu (set up, check, safety tips, remove)
// Before the key is set up, the button walks you through it.
class KeyHomeView extends WatchUi.View {

    static const SETTLE_MS = 800; // back from another screen: presses this soon are leftovers

    var message as String or Null = null;
    private var _msgGood as Boolean = false;
    private var _msgTimer as Later or Null = null;
    var hold as HoldTracker;
    var shownAt as Number = 0;
    private var _opened as Boolean = false;
    // Lock state over Bluetooth: :none, :checking, :live, :away, :error
    private var _bleState as Symbol = :none;
    private var _bleLiveAt as Number = 0;

    function initialize() {
        View.initialize();
        hold = new HoldTracker(method(:onHoldDone));
    }

    function onShow() as Void {
        // Back from another screen: ignore presses for a moment (leftovers).
        // Not when the app opens: "hold the hot key, then hold START" must work.
        shownAt = _opened ? System.getTimer() : -100000;
        _opened = true;
        message = null;
        hold.stop();
        hold.progress = 0.0;
        KeyVin.sync();
        checkCar(false);
        if (gHomeNote != null) {
            showMessage(gHomeNote as String, true);
            gHomeNote = null;
        }
    }

    function onHide() as Void {
        hold.stop();
        if (_msgTimer != null) {
            (_msgTimer as Later).stop();
            _msgTimer = null;
        }
    }

    // Short message on the info line for 5 s (green = good news, red = a problem).
    function showMessage(m as String, good as Boolean) as Void {
        message = m;
        _msgGood = good;
        if (_msgTimer != null) {
            (_msgTimer as Later).stop();
        }
        _msgTimer = new Later();
        (_msgTimer as Later).start(method(:clearMessage), 5000, false);
        WatchUi.requestUpdate();
    }

    function clearMessage() as Void {
        message = null;
        _msgTimer = null;
        WatchUi.requestUpdate();
    }

    // Ask the car "locked or not?" (read-only, never wakes or unlocks it).
    // asked = you pressed UP: try even right after a failed read.
    function checkCar(asked as Boolean) as Void {
        if (!BleKeyStore.ready() || _bleState == :checking) {
            return;
        }
        if (!asked && (!BleKeyStore.autoReadAllowed() || (_bleState == :live && System.getTimer() - _bleLiveAt < 30000))) {
            return;
        }
        var k = bleKey();
        if (k == null || (k as BleKey).isBusy()) {
            return;
        }
        _bleState = :checking;
        WatchUi.requestUpdate();
        (k as BleKey).run(:status, method(:onBleStep), method(:onBleStatus), 30000);
    }

    function onBleStep(step as Symbol) as Void {
    }

    function onBleStatus(ok as Boolean, code as String) as Void {
        if (ok) {
            Cache.setLocked(code.equals("locked"), false);
            _bleState = :live;
            _bleLiveAt = System.getTimer();
            BleKeyStore.autoReadOk();
        } else {
            _bleState = code.equals("not_found") ? :away : :error;
            BleKeyStore.autoReadFailed(code.equals("declined"));
        }
        WatchUi.requestUpdate();
    }

    function isLocked() as Boolean or Null {
        return Cache.bool(Cache.load(), "lk");
    }

    function wantsUnlock() as Boolean {
        return BleKeyStore.ready() && isLocked() == true;
    }

    function unlockNeedsHold() as Boolean {
        return Settings.holdToUnlock();
    }

    // What the big button does now: :vin (add the VIN first), :setup, :act.
    function stage() as Symbol {
        if (BleKeyStore.vin() == null) {
            return :vin;
        }
        return BleKeyStore.ready() ? :act : :setup;
    }

    function doPrimary() as Void {
        var s = stage();
        if (s == :vin) {
            showMessage(WatchUi.loadResource(Rez.Strings.BtErrNoVin) as String, false);
            Commands.vibe(false);
            return;
        }
        if (s == :setup) {
            var v = new BleSetupView(false, 1); // done: close just the setup, back here
            WatchUi.pushView(v, new BleSetupDelegate(v), WatchUi.SLIDE_LEFT);
            return;
        }
        if (wantsUnlock()) {
            var blocked = Commands.unlockBlocked();
            if (blocked != null) {
                showMessage(blocked as String, false);
                Commands.vibe(false);
                return;
            }
            BleUi.run(:unlock);
        } else {
            BleUi.run(:lock);
        }
    }

    // The hold finished: unlock only if the car is STILL locked.
    function onHoldDone() as Void {
        if (wantsUnlock()) {
            doPrimary();
        }
    }

    // The info line: a message, else where the lock state comes from.
    function infoLine() as String {
        var s = stage();
        if (s == :vin) {
            return WatchUi.loadResource(KeyVin.badInSettings ? Rez.Strings.KeyBadVinLine : Rez.Strings.KeyNoVinLine) as String;
        }
        if (s == :setup) {
            return WatchUi.loadResource(Rez.Strings.KeyNotAddedLine) as String;
        }
        if (_bleState == :checking) {
            return WatchUi.loadResource(Rez.Strings.BtStateChecking) as String;
        } else if (_bleState == :live) {
            return WatchUi.loadResource(Rez.Strings.BtStateLive) as String;
        } else if (_bleState == :away) {
            return WatchUi.loadResource(Rez.Strings.BtStateAway) as String;
        }
        return WatchUi.loadResource(Rez.Strings.KeyMoreHint) as String;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        // Ring: the hold-to-confirm progress while START is held.
        if (hold.isHolding() || hold.progress > 0.0) {
            Draw.ring(dc, hold.progress, Graphics.COLOR_ORANGE, Screen.px(dc, 16));
        }

        // Top: this is a Bluetooth key. (Not on watches with a sub-screen
        // window up there: everything else moves below it instead.)
        if (Screen.top() == 0) {
            Draw.route(dc, cx, Screen.y(dc, 0.13), WatchUi.loadResource(Rez.Strings.BtKey) as String, true, Graphics.COLOR_BLUE);
        }

        // Lock state: big padlock word, or "unknown".
        var locked = isLocked();
        var st = stage();
        if (st == :act && locked != null) {
            var c = locked ? Graphics.COLOR_GREEN : Graphics.COLOR_ORANGE;
            var word = WatchUi.loadResource(locked ? Rez.Strings.Locked : Rez.Strings.Unlocked) as String;
            // Medium font, or small if that doesn't fit beside the padlock.
            var font = Graphics.FONT_MEDIUM;
            var tw = dc.getTextWidthInPixels(word, font);
            if (tw + 36 > w * 0.7) {
                font = Graphics.FONT_SMALL;
                tw = dc.getTextWidthInPixels(word, font);
            }
            var ly = Screen.y(dc, 0.36);
            Draw.padlock(dc, cx - tw / 2 - 18, ly, locked, c);
            dc.setColor(Screen.c(c), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx + 12, ly, font, word, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else if (st == :act) {
            dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, Screen.y(dc, 0.36), Graphics.FONT_SMALL, WatchUi.loadResource(Rez.Strings.KeyUnknown) as String,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Info line (wraps): message, or the state of things.
        var info = message != null ? message as String : infoLine();
        var infoColor = message != null ? (_msgGood ? Graphics.COLOR_GREEN : Graphics.COLOR_RED) : Graphics.COLOR_LT_GRAY;
        // (Without a lock state to show, the text gets the space above too.)
        var tall = st != :act;
        var fitted = Screen.fit(dc, info, Graphics.FONT_XTINY, (w * 0.8).toNumber(), ((h - Screen.top()) * (tall ? 0.34 : 0.17)).toNumber());
        dc.setColor(Screen.c(infoColor), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, Screen.y(dc, tall ? 0.44 : 0.56), Graphics.FONT_XTINY, fitted, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // The one big button.
        var label;
        var fill;
        if (st == :vin) {
            label = WatchUi.loadResource(Rez.Strings.KeyAddVinBtn) as String;
            fill = Graphics.COLOR_DK_GRAY;
        } else if (st == :setup) {
            label = WatchUi.loadResource(Rez.Strings.KeySetUpBtn) as String;
            fill = Graphics.COLOR_BLUE;
        } else if (hold.isHolding()) {
            label = WatchUi.loadResource(Rez.Strings.KeepHolding) as String;
            fill = Graphics.COLOR_ORANGE;
        } else if (wantsUnlock() && !Edition.unlockAllowed()) {
            label = WatchUi.loadResource(Rez.Strings.ErrDisabled) as String; // "Unlock is off" (settings)
            fill = Graphics.COLOR_DK_GRAY;
        } else if (wantsUnlock()) {
            label = WatchUi.loadResource(unlockNeedsHold() ? Rez.Strings.HoldToUnlock : Rez.Strings.PressToUnlock) as String;
            fill = Graphics.COLOR_ORANGE;
        } else {
            label = WatchUi.loadResource(Rez.Strings.PressToLock) as String;
            fill = Graphics.COLOR_GREEN;
        }
        var bw = (w * 0.66).toNumber();
        var bh = ((h - Screen.top()) * 0.11).toNumber();
        if (bh < dc.getFontHeight(Graphics.FONT_XTINY) + 4) {
            bh = dc.getFontHeight(Graphics.FONT_XTINY) + 4;
        }
        var by = Screen.y(dc, 0.715);
        var grey = fill == Graphics.COLOR_DK_GRAY;
        dc.setColor(Screen.c(fill), Graphics.COLOR_TRANSPARENT);
        if (grey && Screen.mono()) {
            // Black-and-white screen: a greyed-out button is just an outline.
            dc.setPenWidth(2);
            dc.drawRoundedRectangle(cx - bw / 2, by, bw, bh, bh / 2);
            dc.setPenWidth(1);
        } else {
            dc.fillRoundedRectangle(cx - bw / 2, by, bw, bh, bh / 2);
        }
        if (st == :act && !hold.isHolding() && !grey) {
            Draw.route(dc, cx, by + bh / 2, label, true, Graphics.COLOR_BLACK);
        } else {
            dc.setColor(grey ? Screen.c(Graphics.COLOR_LT_GRAY) : Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, by + bh / 2, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }
}

class KeyHomeDelegate extends WatchUi.BehaviorDelegate {

    const SAME_PRESS_MS = 600; // START also sends a "select": same press

    private var _view as KeyHomeView;
    private var _lastStartMs as Number = -100000;
    private var _pressWantsUnlock as Boolean = false;
    // START went down on THIS screen (a release from another screen does nothing).
    private var _pressedHere as Boolean = false;
    private var _pressedAt as Number = 0;

    function initialize(view as KeyHomeView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    private function needsHold() as Boolean {
        return _view.wantsUnlock() && _view.unlockNeedsHold();
    }

    function onKeyPressed(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() != WatchUi.KEY_ENTER) {
            return false;
        }
        _lastStartMs = System.getTimer();
        if (_view.hold.isHolding()) {
            return true; // key auto-repeat while held
        }
        if (_lastStartMs - _view.shownAt < KeyHomeView.SETTLE_MS) {
            _pressedHere = false;
            return true;
        }
        _pressedHere = true;
        _pressedAt = _lastStartMs;
        _pressWantsUnlock = _view.wantsUnlock();
        if (needsHold()) {
            var blocked = Commands.unlockBlocked();
            if (blocked != null) {
                _view.showMessage(blocked as String, false);
                return true;
            }
            _view.hold.begin();
            WatchUi.requestUpdate();
        }
        return true;
    }

    function onKeyReleased(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() != WatchUi.KEY_ENTER) {
            return false;
        }
        _lastStartMs = System.getTimer();
        var here = _pressedHere && _pressedAt >= _view.shownAt;
        _pressedHere = false;
        if (!here) {
            _view.hold.stop();
            _view.hold.progress = 0.0;
            return true;
        }
        if (_view.hold.isHolding()) {
            if (!_view.hold.end()) {
                _view.showMessage(WatchUi.loadResource(Rez.Strings.HoldLonger) as String, false);
            }
        } else if (_view.hold.progress == 0.0 && !needsHold()) {
            if (_view.wantsUnlock() != _pressWantsUnlock) {
                // The lock state changed while you pressed: never the opposite.
                _view.showMessage(WatchUi.loadResource(Rez.Strings.StateChanged) as String, false);
            } else {
                _view.doPrimary();
            }
        }
        _view.hold.progress = 0.0;
        return true;
    }

    // Screen tap.
    function onSelect() as Boolean {
        if (System.getTimer() - _lastStartMs < SAME_PRESS_MS || System.getTimer() - _view.shownAt < KeyHomeView.SETTLE_MS) {
            return true;
        }
        if (needsHold()) {
            _view.showMessage(WatchUi.loadResource(Rez.Strings.TouchHoldToUnlock) as String, false);
            return true;
        }
        _view.doPrimary();
        return true;
    }

    // Touch and hold = confirmed unlock.
    function onHold(evt as WatchUi.ClickEvent) as Boolean {
        if (_view.wantsUnlock() && System.getTimer() - _view.shownAt >= KeyHomeView.SETTLE_MS) {
            _view.doPrimary();
            return true;
        }
        return false;
    }

    // UP / swipe down: read the car's lock state again.
    function onPreviousPage() as Boolean {
        _view.checkCar(true);
        return true;
    }

    // DOWN / swipe up, or hold UP: the Bluetooth key menu.
    function onNextPage() as Boolean {
        return onMenu();
    }

    function onMenu() as Boolean {
        BleUi.openMenu(0);
        return true;
    }
}
