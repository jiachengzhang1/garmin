import Toybox.Application;
import Toybox.Lang;
import Toybox.Time;

// The last car status, kept on the watch. The glance and the home screen show
// this instantly without any network use.
(:glance)
module Cache {

    function save(st as Dictionary) as Void {
        Storage.setValue("status", st as Dictionary<Storage.KeyType, Storage.ValueType>);
        Storage.setValue("savedAt", Time.now().value());
    }

    // From the car over Bluetooth (a lock/unlock it confirmed, or a state read):
    // update just the lock state.
    function setLocked(locked as Boolean) as Void {
        var st = load();
        if (st == null) {
            st = {};
        }
        st["lk"] = locked;
        // Only the lock state is new: keep the age of everything else (battery,
        // temperatures) honest by not touching "at"/"savedAt".
        Storage.setValue("status", st as Dictionary<Storage.KeyType, Storage.ValueType>);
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
