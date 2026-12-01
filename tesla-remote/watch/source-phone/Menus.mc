import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Lists built fresh each time from the saved status and the enabled features.
module Menus {

    function str(id as ResourceId) as String {
        return WatchUi.loadResource(id) as String;
    }

    function onOff(b as Boolean or Null) as String {
        return str(b == true ? Rez.Strings.On : Rez.Strings.Off);
    }

    function phoneOk() as Boolean {
        return System.getDeviceSettings().phoneConnected;
    }

    // Without the phone: Bluetooth lock/unlock come first, and every
    // phone-only feature says "Needs phone" (choosing it explains why).
    function openActions() as Void {
        var st = Cache.load();
        var phone = phoneOk();
        var needs = str(Rez.Strings.NeedsPhone);
        var m = new WatchUi.Menu2({ :title => str(Rez.Strings.Actions) });
        if (!phone && BleKeyStore.ready()) {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtLockItem), null, :btLock, null));
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtUnlockItem), Settings.holdToUnlock() ? str(Rez.Strings.HoldToConfirm) : null, :btUnlock, null));
        }
        if (Settings.showClimate()) {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.Climate), phone ? onOff(Cache.bool(st, "cl")) : needs, :climate, null));
        }
        if (Settings.showCharging()) {
            m.addItem(new WatchUi.MenuItem(str(Rez.Strings.ChargingMenu), phone ? chargeSub(st) : needs, :charging, null));
        }
        if (Settings.showSentry()) {
            if (phone) {
                m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.SentryMode), null, :sentry, Cache.bool(st, "sen") == true, null));
            } else {
                m.addItem(new WatchUi.MenuItem(str(Rez.Strings.SentryMode), needs, :sentry, null));
            }
        }
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.RefreshLive), phone ? str(Rez.Strings.RefreshSub) : needs, :refresh, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.BtKey), str(BleKeyStore.ready() ? Rez.Strings.BtReady : Rez.Strings.BtNotSetUp), :ble, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.WatchSettings), null, :settings, null));
        WatchUi.pushView(m, new ActionsDelegate(), WatchUi.SLIDE_UP);
    }

    // "Climate goes through your phone…" screen. A toggle flipped by the tap is put back.
    function explainNeedsPhone(item as WatchUi.MenuItem) as Void {
        if (item instanceof WatchUi.ToggleMenuItem) {
            item.setEnabled(!item.isEnabled());
        }
        var body = Lang.format(str(BleKeyStore.ready() ? Rez.Strings.NeedsPhoneBodyBt : Rez.Strings.NeedsPhoneBody), [item.getLabel()]);
        WatchUi.pushView(new InfoView(str(Rez.Strings.NeedsPhoneTitle), body, true), new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
        Commands.vibe(false);
    }

    function chargeSub(st as Dictionary or Null) as String {
        var lim = Cache.num(st, "lim");
        var chg = (st != null && st["chg"] instanceof String) ? st["chg"] as String : "";
        return chg + (lim != null ? (chg.length() > 0 ? " · " : "") + lim.toString() + "%" : "");
    }

    function openClimate() as Void {
        var st = Cache.load();
        var t = Settings.tempC();
        var m = new WatchUi.Menu2({ :title => str(Rez.Strings.Climate) });
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.WarmUp), Lang.format(str(Rez.Strings.WarmUpSub), [Fmt.setTemp(t)]), :warm, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.Defrost), Cache.bool(st, "def") == true ? str(Rez.Strings.On) : str(Rez.Strings.DefrostSub), :defrost, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.CoolDown), Fmt.setTemp(t), :cool, null));
        m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.ClimateToggle), null, :climate, Cache.bool(st, "cl") == true, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.Temperature), Fmt.setTemp(t), :temp, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.DriverSeat), Fmt.seatLevel(Cache.num(st, "shd")), :seatD, null));
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.PassengerSeat), Fmt.seatLevel(Cache.num(st, "shp")), :seatP, null));
        m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.WheelHeat), null, :wheel, Cache.bool(st, "wh") == true, null));
        WatchUi.pushView(m, new ClimateDelegate(), WatchUi.SLIDE_LEFT);
    }

    function openCharging() as Void {
        var st = Cache.load();
        var m = new WatchUi.Menu2({ :title => str(Rez.Strings.ChargingMenu) });
        var portOpen = Cache.bool(st, "port") == true;
        m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.ChargePort), { :enabled => str(Rez.Strings.Open), :disabled => str(Rez.Strings.Closed) }, :port, portOpen, null));
        var chg = (st != null && st["chg"] instanceof String) ? st["chg"] as String : "";
        m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.ChargeToggle), chg.length() > 0 ? chg : null, :charge, chg.equals("Charging"), null));
        var lim = Cache.num(st, "lim");
        m.addItem(new WatchUi.MenuItem(str(Rez.Strings.ChargeLimit), lim != null ? lim.toString() + "%" : "--", :limit, null));
        WatchUi.pushView(m, new ChargeDelegate(), WatchUi.SLIDE_LEFT);
    }

    function openSeat(seat as String, parent as WatchUi.MenuItem) as Void {
        var m = new WatchUi.Menu2({ :title => str(seat.equals("d") ? Rez.Strings.DriverSeat : Rez.Strings.PassengerSeat) });
        for (var l = 0; l <= 3; l++) {
            m.addItem(new WatchUi.MenuItem(Fmt.seatLevel(l), null, l, null));
        }
        WatchUi.pushView(m, new SeatDelegate(seat, parent), WatchUi.SLIDE_LEFT);
    }

    // On-watch copies of the "show" switches (same values as in Garmin Connect).
    // Safety settings (hold to unlock, on-wrist check) are deliberately NOT here:
    // they can only be changed from your phone, not from a borrowed watch.
    function openSettings() as Void {
        var m = new WatchUi.Menu2({ :title => str(Rez.Strings.WatchSettings) });
        m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.ShowClimate), null, "showClimate", Settings.flag("showClimate", true), null));
        m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.ShowCharging), null, "showCharging", Settings.flag("showCharging", true), null));
        m.addItem(new WatchUi.ToggleMenuItem(str(Rez.Strings.ShowSentry), null, "showSentry", Settings.flag("showSentry", true), null));
        WatchUi.pushView(m, new SettingsDelegate(), WatchUi.SLIDE_LEFT);
    }
}

// Keeps a menu switch honest: it shows `target` only if the command worked.
// (A Menu2 toggle flips the moment you tap it, before the car has answered.)
class ToggleSync {
    private var _item as WatchUi.ToggleMenuItem;
    private var _target as Boolean;

    function initialize(item as WatchUi.ToggleMenuItem, target as Boolean) {
        _item = item;
        _target = target;
    }

    function done(ok as Boolean) as Void {
        _item.setEnabled(ok ? _target : !_target);
        WatchUi.requestUpdate();
    }
}

// After a successful change, show the new value in the menu (e.g. "90%").
class SubLabelSync {
    private var _item as WatchUi.MenuItem;
    private var _text as String;

    function initialize(item as WatchUi.MenuItem, text as String) {
        _item = item;
        _text = text;
    }

    function done(ok as Boolean) as Void {
        if (ok) {
            _item.setSubLabel(_text);
            WatchUi.requestUpdate();
        }
    }
}

function runToggle(item as WatchUi.MenuItem, onPayload as String, offPayload as String, title as String) as Void {
    var t = item as WatchUi.ToggleMenuItem;
    var on = t.isEnabled();
    Commands.runThen(on ? onPayload : offPayload, title, new ToggleSync(t, on).method(:done));
}

class ActionsDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :btLock) {
            BleUi.pick(:lock, item);
            return;
        } else if (id == :btUnlock) {
            BleUi.pick(:unlock, item);
            return;
        }
        if ((id == :climate || id == :charging || id == :sentry || id == :refresh) && !Menus.phoneOk()) {
            Menus.explainNeedsPhone(item);
            return;
        }
        if (id == :climate) {
            Menus.openClimate();
        } else if (id == :charging) {
            Menus.openCharging();
        } else if (id == :sentry) {
            runToggle(item, "cmd=sentry_on", "cmd=sentry_off", Menus.str(Rez.Strings.SentryMode));
        } else if (id == :refresh) {
            Commands.run("cmd=refresh", Menus.str(Rez.Strings.RefreshLive));
        } else if (id == :ble) {
            BleUi.openMenu(1); // above the Actions menu
        } else if (id == :settings) {
            Menus.openSettings();
        }
    }
}

class ClimateDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var t = Settings.tempC().format("%.1f");
        var title = item.getLabel();
        if (id == :warm) {
            Commands.run("cmd=preset_warm&t=" + t + "&s=" + (Settings.warmSeat() ? "1" : "0") + "&w=" + (Settings.warmWheel() ? "1" : "0"), title);
        } else if (id == :defrost) {
            Commands.run(Cache.bool(Cache.load(), "def") == true ? "cmd=defrost_off" : "cmd=defrost_on", title);
        } else if (id == :cool) {
            Commands.run("cmd=preset_cool&t=" + t, title);
        } else if (id == :climate) {
            runToggle(item, "cmd=climate_on", "cmd=climate_off", title);
        } else if (id == :temp) {
            var picker = new ValuePickerView(title, Settings.tempC(), 15.0, 28.0, 0.5, :temp, item);
            WatchUi.pushView(picker, new ValuePickerDelegate(picker), WatchUi.SLIDE_LEFT);
        } else if (id == :seatD) {
            Menus.openSeat("d", item);
        } else if (id == :seatP) {
            Menus.openSeat("p", item);
        } else if (id == :wheel) {
            runToggle(item, "cmd=wheel_heat&on=1", "cmd=wheel_heat&on=0", title);
        }
    }
}

class SeatDelegate extends WatchUi.Menu2InputDelegate {
    private var _seat as String;
    private var _parent as WatchUi.MenuItem;

    function initialize(seat as String, parent as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        _seat = seat;
        _parent = parent;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var level = item.getId() as Number;
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        Commands.runThen("cmd=seat_heat&seat=" + _seat + "&level=" + level.toString(), item.getLabel(),
            new SubLabelSync(_parent, Fmt.seatLevel(level)).method(:done));
    }
}

class ChargeDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var title = item.getLabel();
        if (id == :port) {
            var toggle = item as WatchUi.ToggleMenuItem;
            if (toggle.isEnabled()) {
                // Opening the port is a "hold to confirm" action. Undo the
                // toggle's own flip until the command actually runs.
                toggle.setEnabled(false);
                var v = new HoldConfirmView(Menus.str(Rez.Strings.HoldToOpenPort),
                    new CloudAction("cmd=charge_port_open", title, new ToggleSync(toggle, true).method(:done)).method(:go));
                WatchUi.pushView(v, new HoldConfirmDelegate(v), WatchUi.SLIDE_LEFT);
            } else {
                Commands.runThen("cmd=charge_port_close", title, new ToggleSync(toggle, false).method(:done));
            }
        } else if (id == :charge) {
            runToggle(item, "cmd=charge_start", "cmd=charge_stop", title);
        } else if (id == :limit) {
            var lim = Cache.num(Cache.load(), "lim");
            var picker = new ValuePickerView(title, lim != null ? lim.toFloat() : 80.0, 50.0, 100.0, 5.0, :limit, item);
            WatchUi.pushView(picker, new ValuePickerDelegate(picker), WatchUi.SLIDE_LEFT);
        }
    }
}

class SettingsDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        Application.Properties.setValue(item.getId() as String, (item as WatchUi.ToggleMenuItem).isEnabled());
    }
}
