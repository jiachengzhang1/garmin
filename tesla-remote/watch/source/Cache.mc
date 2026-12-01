import Toybox.Application;
import Toybox.Lang;
import Toybox.Time;

// The last car status, kept on the watch. The glance and the home screen show
// this instantly without any network use.
(:glance)
module Cache {

    // A status from the server. Its lock state is Tesla's copy, which can be
    // older than what the car itself just told this watch (a Bluetooth read,
    // or a lock/unlock the car confirmed): the newer one wins.
    function save(st as Dictionary) as Void {
        Storage.setValue("status", merge(load(), st) as Dictionary<Storage.KeyType, Storage.ValueType>);
        Storage.setValue("savedAt", Time.now().value());
    }

    // New server status + the old saved one → what to keep. (Tested.)
    function merge(old as Dictionary or Null, st as Dictionary) as Dictionary {
        var lkAt = old != null ? num(old, "lkAt") : null;
        var at = num(st, "at");
        if (lkAt != null && old != null && old["lk"] instanceof Boolean && (at == null || (at as Number) < (lkAt as Number))) {
            st["lk"] = old["lk"];
            st["lkAt"] = lkAt;
        }
        return st;
    }

    // The car itself said so: update just the lock state.
    // signed = a lock/unlock the car confirmed (its signed reply, or the
    // server's "done"): remembered with its time, so an older server copy
    // can't overwrite it. A Bluetooth state READ is unsigned, so it isn't
    // (the home screen keeps it on screen while it's fresh instead).
    function setLocked(locked as Boolean, signed as Boolean) as Void {
        var st = load();
        if (st == null) {
            st = {};
        }
        st["lk"] = locked;
        if (signed) {
            st["lkAt"] = Time.now().value();
        } else {
            st.remove("lkAt");
        }
        // Only the lock state is new: keep the age of everything else (battery,
        // temperatures) honest by not touching "at"/"savedAt".
        Storage.setValue("status", st as Dictionary<Storage.KeyType, Storage.ValueType>);
    }

    // Different car (or none): drop the lock state, keep nothing misleading.
    function forgetLock() as Void {
        var st = load();
        if (st != null) {
            st.remove("lk");
            st.remove("lkAt");
            Storage.setValue("status", st as Dictionary<Storage.KeyType, Storage.ValueType>);
        }
    }

    function load() as Dictionary or Null {
        var st = Storage.getValue("status");
        return (st instanceof Dictionary) ? st : null;
    }

    // Seconds since the car reported this data (falls back to when we saved it).
    function ageSeconds() as Number or Null {
        var st = load();
        var at = null;
        if (st != null && st["at"] instanceof Number && (st["at"] as Number) > 0) {
            at = st["at"] as Number;
        } else {
            var saved = Storage.getValue("savedAt");
            if (saved instanceof Number) {
                at = saved;
            }
        }
        if (at == null) {
            return null;
        }
        var age = Time.now().value() - at;
        return age < 0 ? 0 : age;
    }

    function bool(st as Dictionary or Null, key as String) as Boolean or Null {
        if (st == null) {
            return null;
        }
        var v = st[key];
        return (v instanceof Boolean) ? v : null;
    }

    function num(st as Dictionary or Null, key as String) as Number or Null {
        if (st == null) {
            return null;
        }
        var v = st[key];
        if (v instanceof Number) {
            return v;
        }
        if (v instanceof Float || v instanceof Double || v instanceof Long) {
            return (v as Numeric).toNumber();
        }
        return null;
    }

    function float(st as Dictionary or Null, key as String) as Float or Null {
        if (st == null) {
            return null;
        }
        var v = st[key];
        if (v instanceof Number || v instanceof Float || v instanceof Double || v instanceof Long) {
            return (v as Numeric).toFloat();
        }
        return null;
    }
}
