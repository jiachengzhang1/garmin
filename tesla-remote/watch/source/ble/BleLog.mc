import Toybox.Application;
import Toybox.Lang;
import Toybox.Time;

// Bluetooth locks/unlocks happen without the phone, so your server never saw
// them. They're kept here (at most 20) and reported once the phone is back:
// you then get the same log line and "car unlocked" email as for the phone path.
module BleLog {

    const KEY = "bleLog";
    const MAX = 20;

    function entries() as Array<Array> {
        var v = Storage.getValue(KEY);
        return (v instanceof Array) ? v as Array<Array> : [] as Array<Array>;
    }

    // st: "sent" (on its way, not confirmed) or "ok" (the car confirmed it).
    // Returns the entry's time, to mark that exact entry confirmed later.
    function add(action as Symbol, st as String) as Number {
        var at = Time.now().value();
        var list = entries();
        list.add([at, action == :unlock ? "unlock" : "lock", st]);
        if (list.size() > MAX) {
            list = list.slice(list.size() - MAX, null);
        }
        Storage.setValue(KEY, list as Array<Storage.ValueType>);
        return at;
    }

    // The oldest report as a signed-payload string, or null if none.
    function nextPayload() as String or Null {
        var list = entries();
        if (list.size() == 0) {
            return null;
        }
        var e = list[0];
        var st = (e.size() > 2 && e[2] instanceof String) ? e[2] as String : "ok";
        // The server only takes times within the last 14 days (and not ahead).
        // A report older than that must still arrive (an unlock alert!), so
        // send the oldest time it accepts rather than have it refused and dropped.
        var at = e[0] as Number;
        var now = Time.now().value();
        var oldest = now - 13 * 24 * 3600;
        if (at < oldest) {
            at = oldest;
        } else if (at > now) {
            at = now;
        }
        return "ev=" + (e[1] as String) + "&at=" + at.toString() + "&st=" + st;
    }

    // The car confirmed the entry logged at `at`. If that "sent" entry was
    // already reported (phone came back mid-action), report the confirmation
    // as a new entry with the same time.
    function markOk(at as Number, action as Symbol) as Void {
        var ev = action == :unlock ? "unlock" : "lock";
        var list = entries();
        for (var i = list.size() - 1; i >= 0; i--) {
            var e = list[i];
            if (e[0] == at && ev.equals(e[1] as String)) {
                list[i] = [at, ev, "ok"];
                Storage.setValue(KEY, list as Array<Storage.ValueType>);
                return;
            }
        }
        list.add([at, ev, "ok"]);
        if (list.size() > MAX) {
            list = list.slice(list.size() - MAX, null);
        }
        Storage.setValue(KEY, list as Array<Storage.ValueType>);
    }

    function dropFirst() as Void {
        var list = entries();
        if (list.size() > 0) {
            Storage.setValue(KEY, list.slice(1, null) as Array<Storage.ValueType>);
        }
    }
}

// Sends the waiting reports one at a time. Stops at the first network
// problem and tries again next time the status loads.
class BleLogSender {

    private var _sending as Boolean = false;

    function initialize() {
    }

    function isSending() as Boolean {
        return _sending;
    }

    function flush() as Void {
        if (_sending) {
            return;
        }
        var p = BleLog.nextPayload();
        if (p == null) {
            return;
        }
        _sending = true;
        getApi().sendEvent(p as String, method(:onSent));
    }

    function onSent(code as Number, data as Dictionary or Null) as Void {
        _sending = false;
        // 200 = recorded; 400 = the server will never take it (e.g. too old): drop it.
        if (code == 200 || code == 400) {
            BleLog.dropFirst();
            flush();
        }
    }
}

var gBleLogSender as BleLogSender or Null = null;

function bleLogSender() as BleLogSender {
    if (gBleLogSender == null) {
        gBleLogSender = new BleLogSender();
    }
    return gBleLogSender as BleLogSender;
}
