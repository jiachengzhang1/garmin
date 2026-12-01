import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;

// Bluetooth debug log, for troubleshooting at the car.
// Kept in app storage (last MAX lines), shown under Bluetooth key > Debug log,
// and printed (a sideloaded app's prints land in GARMIN/APPS/LOGS/ on the watch).
// Never logs keys, session keys or the VIN: only steps, sizes, signal
// strengths, error codes and message field numbers.
module BleDebug {

    const KEY = "dbg";
    const MAX = 150;

    var _lines as Array<String> or Null = null;
    var _t0 as Number = 0;

    function lines() as Array<String> {
        if (_lines == null) {
            var v = null;
            try {
                v = Storage.getValue(KEY);
            } catch (e) {
                v = null;
            }
            _lines = (v instanceof Array) ? v as Array<String> : [] as Array<String>;
        }
        return _lines as Array<String>;
    }

    // Start a new section (one action), with the wall-clock time.
    function mark(title as String) as Void {
        _t0 = System.getTimer();
        var t = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        put("== " + title + " " + t.hour.format("%02d") + ":" + t.min.format("%02d") + ":" + t.sec.format("%02d"));
    }

    // One step, stamped with seconds since the last mark.
    function add(msg as String) as Void {
        var s = (System.getTimer() - _t0) / 1000.0;
        put(s.format("%.1f") + " " + msg);
    }

    function clear() as Void {
        _lines = [] as Array<String>;
        save();
    }

    function put(line as String) as Void {
        System.println("BLE " + line);
        var l = lines();
        l.add(line);
        if (l.size() > MAX) {
            _lines = l.slice(l.size() - MAX, null);
        }
        save();
    }

    function save() as Void {
        try {
            Storage.setValue(KEY, lines() as Array<Application.Storage.ValueType>);
        } catch (e) {
            // full storage must never break the key itself
        }
    }

    // Readable name for an action or phase symbol.
    function sym(x as Symbol) as String {
        var names = { :status => "status", :lock => "lock", :unlock => "unlock", :addKey => "addKey",
            :check => "check", :connecting => "connecting", :handshake => "handshake",
            :command => "command", :none => "none" } as Dictionary<Symbol, String>;
        var n = names.get(x);
        return n != null ? n as String : x.toString();
    }

    // "[6,7,12,13]": which protobuf fields a message has (no contents).
    function fields(d as Dictionary<Number, Number or ByteArray> or Null) as String {
        if (d == null) {
            return "undecodable";
        }
        var k = (d as Dictionary).keys();
        var nums = [] as Array<Number>;
        for (var i = 0; i < k.size(); i++) {
            nums.add(k[i] as Number);
        }
        // small sort, so the same message always reads the same
        for (var i = 1; i < nums.size(); i++) {
            var x = nums[i];
            var j = i - 1;
            while (j >= 0 && nums[j] > x) {
                nums[j + 1] = nums[j];
                j--;
            }
            nums[j + 1] = x;
        }
        return nums.toString();
    }

    // Short summary of a message from the car: size, fields, status and
    // which kind of signature it carries (field numbers only).
    function reply(message as ByteArray) as String {
        var d = Pb.parse(message);
        var s = message.size().toString() + "B " + fields(d);
        if (d == null) {
            return s;
        }
        var st = Pb.getBytes(d, 12);
        if (st != null) {
            var sd = Pb.parse(st as ByteArray);
            s += " op=" + Pb.getNumber(sd, 1).toString() + " fault=" + Pb.getNumber(sd, 2).toString();
        }
        var sig = Pb.getBytes(d, 13);
        if (sig != null) {
            s += " sig" + fields(Pb.parse(sig as ByteArray));
        }
        var payload = Pb.getBytes(d, 10);
        if (payload != null) {
            s += " pl=" + (payload as ByteArray).size().toString() + "B";
        }
        return s;
    }
}
