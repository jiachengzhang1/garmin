import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Home screen: battery ring, lock state, climate/charging/Sentry, temperatures,
// how old the data is, and ONE big action that matches the car's state.
//   START (or tap)  = Lock, or hold to Unlock
//   UP              = refresh (cached, never wakes the car)
//   DOWN / MENU     = more actions (Bluetooth key menu when the phone is away)
// Phone away + Bluetooth key set up: Lock/Unlock go straight to the car.
class HomeView extends WatchUi.View {

    var loading as Boolean = false;
    var message as String or Null = null;
    private var _msgGood as Boolean = false; // good news (green) vs a problem (red)
    private var _msgTimer as Later or Null = null;
    private var _phoneTimer as Later or Null = null;
    private var _lastPhone as Boolean = true;
    var hold as HoldTracker;
    private var _fetched as Boolean = false;
    // Lock state read over Bluetooth (phone away): :none, :checking, :live, :away, :error
    private var _bleState as Symbol = :none;
    private var _bleFailAt as Number = 0;      // when the last automatic read failed
    private var _bleDeclined as Boolean = false; // you declined the watch's Bluetooth prompt

    function initialize() {
        View.initialize();
        hold = new HoldTracker(method(:onHoldDone));
    }

    // Short hints disappear after 5 s.
    function showMessage(m as String) as Void {
        showMessageFor(m, false);
    }

    // sticky = stays until fixed (e.g. "needs re-pairing"): it needs you to act.
    // Good news, e.g. "Phone connected". Disappears after 5 s.
    function showGood(m as String) as Void {
        showMessageFor(m, false);
        _msgGood = true;
    }

    function showMessageFor(m as String, sticky as Boolean) as Void {
        message = m;
        _msgGood = false;
        if (_msgTimer != null) {
            (_msgTimer as Later).stop();
            _msgTimer = null;
        }
        if (!sticky) {
            _msgTimer = new Later();
            (_msgTimer as Later).start(method(:clearMessage), 5000, false);
        }
        WatchUi.requestUpdate();
    }

    function clearMessage() as Void {
        message = null;
        _msgTimer = null;
        WatchUi.requestUpdate();
    }

    function onShow() as Void {
        message = null;
        // Coming back from another screen: never leave a half-drawn hold ring.
        hold.stop();
        hold.progress = 0.0;
        if (!_fetched || Commands.consumeStale()) {
            _fetched = true;
            refresh(false);
        }
        checkCarOverBle();
        watchPhone();
    }

    function onHide() as Void {
        hold.stop();
        if (_phoneTimer != null) {
            (_phoneTimer as Later).stop();
            _phoneTimer = null;
        }
        if (_msgTimer != null) {
            (_msgTimer as Later).stop();
            _msgTimer = null;
        }
    }

    // Reads Tesla's cached copy via the server. Free of car wake-ups.
    // userAsked: you pressed UP, so say so if it can't work right now.
    function refresh(userAsked as Boolean) as Void {
        if (!phoneOk()) {
            if (userAsked) {
                showMessage(WatchUi.loadResource(Rez.Strings.RefreshNeedsPhone) as String);
                Commands.vibe(false);
            }
            return;
        }
        if (getApi().isBusy()) {
            return;
        }
        loading = true;
        message = null;
        WatchUi.requestUpdate();
        getApi().getStatus(method(:onStatus));
    }

    function onStatus(code as Number, data as Dictionary or Null) as Void {
        loading = false;
        if (code == 200 && data != null) {
            if (data["st"] instanceof Dictionary) {
                Cache.save(data["st"] as Dictionary);
            }
            if (data["f"] instanceof Array) {
                Settings.saveServerFeatures(data["f"] as Array);
            }
            if (data["vin"] instanceof String) {
                BleKeyStore.saveVin(data["vin"] as String); // for Bluetooth lock/unlock
            }
            bleLogSender().flush(); // Bluetooth locks/unlocks done while the phone was away
        } else if (code != Communications.BLE_CONNECTION_UNAVAILABLE) { // the button shows that one
            showMessageFor(Errors.http(code, data), Errors.needsAction(code));
        }
        WatchUi.requestUpdate();
    }

    function isLocked() as Boolean or Null {
        return Cache.bool(Cache.load(), "lk");
    }

    // What the big action does right now.
    function wantsUnlock() as Boolean {
        return isLocked() == true;
    }

    function unlockNeedsHold() as Boolean {
        return Settings.holdToUnlock();
    }

    function phoneOk() as Boolean {
        return System.getDeviceSettings().phoneConnected;
    }

    // While this screen is open, look at the phone link every 3 s (a cheap
    // flag read; the screen is only redrawn when it changes):
    //   phone lost → "No phone" + read the lock state over Bluetooth
    //   phone back → "Phone connected" + refresh
    function watchPhone() as Void {
        if (_phoneTimer == null) {
            _phoneTimer = new Later();
            (_phoneTimer as Later).start(method(:onPhoneTick), 3000, true);
        }
        onPhoneTick(); // also catches a change while another screen was open
    }

    function onPhoneTick() as Void {
        var now = phoneOk();
        if (now == _lastPhone) {
            return;
        }
        _lastPhone = now;
        if (now) {
            _bleState = :none;
            refresh(false); // (clears messages, so the good news goes after)
            showGood(WatchUi.loadResource(Rez.Strings.PhoneBack) as String);
        } else {
            checkCarOverBle();
        }
        WatchUi.requestUpdate();
    }

    // Phone away: ask the car over Bluetooth whether it's locked (read-only,
    // never wakes it), so the big button offers the right action. The
    // connection then stays up 30 s, so a press acts at once.
    function checkCarOverBle() as Void {
        if (phoneOk() || !BleKeyStore.ready() || _bleState == :checking) {
            return;
        }
        // Automatic reads must not nag: none after you declined the watch's
        // "open connection" prompt (it would just ask again), and none for a
        // minute after one failed (each return to this screen would retry).
        // Pressing lock/unlock always tries.
        if (_bleDeclined || ((_bleState == :error || _bleState == :away) && System.getTimer() - _bleFailAt < 60000)) {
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

    // Phone away: where the screen's data comes from (or why lock/unlock can't work).
    function awayLine() as String {
        if (!BleKeyStore.ready()) {
            return WatchUi.loadResource(Rez.Strings.BtNotReadyLine) as String;
        }
        if (_bleState == :checking) {
            return WatchUi.loadResource(Rez.Strings.BtStateChecking) as String;
        } else if (_bleState == :live) {
            return WatchUi.loadResource(Rez.Strings.BtStateLive) as String;
        } else if (_bleState == :away) {
            return WatchUi.loadResource(Rez.Strings.BtStateAway) as String;
        }
        var age = Cache.ageSeconds();
        if (age != null && (age as Number) < 60) {
            return WatchUi.loadResource(Rez.Strings.LastDataNow) as String;
        }
        return Lang.format(WatchUi.loadResource(Rez.Strings.LastData) as String, [Fmt.age(age)]);
    }

    function onBleStep(step as Symbol) as Void {
    }

    function onBleStatus(ok as Boolean, code as String) as Void {
        if (ok) {
            Cache.setLocked(code.equals("locked"));
            _bleState = :live;
        } else {
            _bleState = code.equals("not_found") ? :away : :error;
            _bleFailAt = System.getTimer();
            _bleDeclined = code.equals("declined");
        }
        WatchUi.requestUpdate();
    }

    function unlockBlocked() as String or Null {
        return Commands.unlockBlocked();
    }

    // Without the phone, lock/unlock still works over Bluetooth once this
    // watch's key has been added to the car.
    function bluetooth() as Boolean {
        return !phoneOk() && BleKeyStore.ready();
    }

    // Can the big button do anything right now?
    function canAct() as Boolean {
        return phoneOk() || BleKeyStore.ready();
    }

    function doPrimary() as Void {
        if (!canAct()) {
            // No phone and no Bluetooth key: the only way forward is the key setup.
            BleUi.openMenu();
            return;
        }
        var ble = bluetooth();
        if (wantsUnlock()) {
            var blocked = unlockBlocked();
            if (blocked != null) {
                showMessage(blocked as String);
                return;
            }
            if (ble) {
                BleUi.run(:unlock);
            } else {
                Commands.run("cmd=unlock", WatchUi.loadResource(Rez.Strings.PressToUnlock) as String);
            }
        } else if (ble) {
            BleUi.run(:lock);
        } else {
            Commands.run("cmd=lock", WatchUi.loadResource(Rez.Strings.PressToLock) as String);
        }
    }

    // The hold finished. Only unlock if the car is STILL locked: if a status
    // update changed things mid-hold, do nothing rather than the opposite.
    function onHoldDone() as Void {
        if (wantsUnlock()) {
            doPrimary();
        }
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        var st = Cache.load();
        var bat = Cache.num(st, "bat");
        var locked = Cache.bool(st, "lk");

        // Battery ring, or the hold-to-confirm ring while START is held.
        if (hold.isHolding() || hold.progress > 0.0) {
            Draw.ring(dc, hold.progress, Graphics.COLOR_ORANGE, 16);
        } else {
            Draw.ring(dc, bat != null ? bat.toFloat() / 100.0 : 0.0, bat != null ? Draw.batteryColor(bat) : Graphics.COLOR_DK_GRAY, 14);
        }

        // Without the phone nothing can reach the car: the button says so
        // (greyed out) and the screen recovers by itself when it's back.
        var phone = phoneOk();

        // Lock state: icon + word.
        if (locked != null) {
            var c = locked ? Graphics.COLOR_GREEN : Graphics.COLOR_ORANGE;
            var word = WatchUi.loadResource(locked ? Rez.Strings.Locked : Rez.Strings.Unlocked) as String;
            var tw = dc.getTextWidthInPixels(word, Graphics.FONT_SMALL);
            Draw.padlock(dc, cx - tw / 2 - 18, (h * 0.22).toNumber(), locked, c);
            dc.setColor(c, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx + 12, h * 0.22, Graphics.FONT_SMALL, word, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Battery % and range.
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.38, Graphics.FONT_NUMBER_MEDIUM, bat != null ? bat.toString() + "%" : "--", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.535, Graphics.FONT_TINY, Fmt.distance(Cache.num(st, "rng")), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // What's running: climate / charging / Sentry.
        var parts = [] as Array<String>;
        if (Cache.bool(st, "cl") == true) {
            parts.add(Lang.format(WatchUi.loadResource(Rez.Strings.ClimateOn) as String, [Fmt.setTemp(Cache.float(st, "tset") != null ? Cache.float(st, "tset") as Float : Settings.tempC())]));
        }
        var chg = (st != null && st["chg"] instanceof String) ? st["chg"] as String : "";
        if (chg.equals("Charging")) {
            parts.add(WatchUi.loadResource(Rez.Strings.Charging) as String);
        }
        if (Cache.bool(st, "sen") == true) {
            parts.add(WatchUi.loadResource(Rez.Strings.Sentry) as String);
        }
        var y = h * 0.605;
        if (parts.size() > 0) {
            var line = parts[0];
            for (var i = 1; i < parts.size(); i++) {
                line += " · " + parts[i];
            }
            dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, y, Graphics.FONT_XTINY, line, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        // The info line (widest spot above the button): a message (red problem /
        // green good news), else temperatures, else (phone away) how fresh the screen is.
        var info;
        var infoColor = Graphics.COLOR_LT_GRAY;
        if (message != null) {
            info = message as String;
            infoColor = _msgGood ? Graphics.COLOR_GREEN : Graphics.COLOR_RED;
        } else if (phoneOk()) {
            info = Lang.format(WatchUi.loadResource(Rez.Strings.InsideOutside) as String,
                [Fmt.temp(Cache.float(st, "tin")), Fmt.temp(Cache.float(st, "tout"))]);
        } else {
            info = awayLine();
        }
        var infoFit = Graphics.fitTextToArea(info, Graphics.FONT_XTINY, (w * 0.8).toNumber(), (h * 0.1).toNumber(), true);
        dc.setColor(infoColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.668, Graphics.FONT_XTINY, infoFit, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // The one big action.
        var active = canAct();
        var label;
        if (!active) {
            label = WatchUi.loadResource(Rez.Strings.NeedsPhone) as String;
        } else if (hold.isHolding()) {
            label = WatchUi.loadResource(Rez.Strings.KeepHolding) as String;
        } else if (wantsUnlock()) {
            label = WatchUi.loadResource(unlockNeedsHold() ? Rez.Strings.HoldToUnlock : Rez.Strings.PressToUnlock) as String;
        } else {
            label = WatchUi.loadResource(Rez.Strings.PressToLock) as String;
        }
        if (active && !phone && !hold.isHolding()) {
            label = Lang.format(WatchUi.loadResource(Rez.Strings.BtLabel) as String, [label]); // "… · Bluetooth"
        }
        var bw = (w * 0.66).toNumber();
        var bh = (h * 0.11).toNumber();
        var by = (h * 0.715).toNumber();
        dc.setColor(!active ? Graphics.COLOR_DK_GRAY : (wantsUnlock() ? Graphics.COLOR_ORANGE : Graphics.COLOR_GREEN), Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - bw / 2, by, bw, bh, bh / 2);
        dc.setColor(!active ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, by + bh / 2, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Bottom line: loading, "No phone", or the data's age.
        var bottom;
        var bottomColor = Graphics.COLOR_LT_GRAY;
        var noPhoneIcon = false;
        if (loading) {
            bottom = WatchUi.loadResource(Rez.Strings.Loading) as String;
        } else if (!phone) {
            // Everything shown is the last saved status; only lock/unlock can still work.
            bottom = WatchUi.loadResource(Rez.Strings.ErrNoPhone) as String;
            bottomColor = Graphics.COLOR_ORANGE;
            noPhoneIcon = true;
        } else {
            bottom = Fmt.age(Cache.ageSeconds());
        }
        var fitted = Graphics.fitTextToArea(bottom, Graphics.FONT_XTINY, (w * 0.58).toNumber(), (h * 0.1).toNumber(), true);
        var by2 = (h * 0.87).toNumber();
        var tx = cx;
        if (noPhoneIcon) {
            var tw2 = dc.getTextWidthInPixels(fitted as String, Graphics.FONT_XTINY);
            tx = cx + 12;
            Draw.phone(dc, tx - tw2 / 2 - 17, by2, bottomColor, true);
        }
        dc.setColor(bottomColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(tx, by2, Graphics.FONT_XTINY, fitted, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class HomeDelegate extends WatchUi.BehaviorDelegate {

    // START presses also produce a "select" event; taps on the screen produce
    // only "select". A select within this window after a START event is the
    // same press and is ignored.
    const SAME_PRESS_MS = 600;

    private var _view as HomeView;
    private var _lastStartMs as Number = -100000;
    private var _pressWantsUnlock as Boolean = false; // what the button offered when you pressed it

    function initialize(view as HomeView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    private function needsHold() as Boolean {
        return _view.wantsUnlock() && _view.unlockNeedsHold();
    }

    // START pressed: begin the hold for unlock (lock happens on release).
    function onKeyPressed(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() != WatchUi.KEY_ENTER) {
            return false;
        }
        _lastStartMs = System.getTimer();
        if (_view.hold.isHolding()) {
            return true; // key auto-repeat while held: keep the hold going
        }
        _pressWantsUnlock = _view.wantsUnlock();
        if (!_view.canAct()) {
            return true; // greyed out; released → doPrimary buzzes
        }
        if (needsHold()) {
            var blocked = _view.unlockBlocked();
            if (blocked != null) {
                _view.showMessage(blocked as String);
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
        if (_view.hold.isHolding()) {
            if (!_view.hold.end()) {
                _view.showMessage(WatchUi.loadResource(Rez.Strings.HoldLonger) as String);
            }
        } else if (_view.hold.progress == 0.0 && (!needsHold() || !_view.canAct())) {
            if (_view.canAct() && _view.wantsUnlock() != _pressWantsUnlock) {
                // The car's state changed while you pressed (e.g. a Bluetooth
                // read came in): never do the opposite of what the button said.
                _view.showMessage(WatchUi.loadResource(Rez.Strings.StateChanged) as String);
            } else {
                _view.doPrimary(); // Lock (or Unlock when hold is off); buzzes if no phone
            }
        }
        _view.hold.progress = 0.0;
        return true;
    }

    // Screen tap. (Also fired by START; ignored then, see SAME_PRESS_MS.)
    function onSelect() as Boolean {
        if (System.getTimer() - _lastStartMs < SAME_PRESS_MS) {
            return true;
        }
        if (needsHold()) {
            _view.showMessage(WatchUi.loadResource(Rez.Strings.TouchHoldToUnlock) as String);
            return true;
        }
        _view.doPrimary();
        return true;
    }

    // Touch and hold = confirmed unlock.
    function onHold(evt as WatchUi.ClickEvent) as Boolean {
        if (_view.wantsUnlock()) {
            _view.doPrimary();
            return true;
        }
        return false;
    }

    // UP / swipe down: refresh (never wakes the car).
    function onPreviousPage() as Boolean {
        _view.refresh(true);
        return true;
    }

    // DOWN / swipe up, or hold UP (menu): more actions.
    function onNextPage() as Boolean {
        return onMenu();
    }

    // The same list with or without the phone; without it, phone-only
    // features are marked "Needs phone" and Bluetooth lock/unlock come first.
    function onMenu() as Boolean {
        Menus.openActions();
        return true;
    }
}
