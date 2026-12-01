import Toybox.Lang;

// Reading a car's Bluetooth advertisement.
//
// A Tesla advertises two things:
//   - an iBeacon (Apple manufacturer data) with one UUID shared by ALL Teslas
//   - its name "S" + hex(SHA1(VIN)[0:8]) + "C", which identifies YOUR car
// The iBeacon fills the advertising packet (30 of 31 bytes), so the name
// travels in the "scan response" (byte capture in Martin Herfurt's TEMPA
// talk, MCH2022, "Emulating a Tesla Vehicle"; Tesla's own Go library scans
// actively to get it). Garmin watches scan passively and never see scan
// responses, so on the watch the name is often missing. Then the beacon is
// all there is: BleKey picks the strongest one, and the car-key check in the
// handshake (TeslaSession, "wrong_car") refuses any car that isn't yours.
module TeslaAdv {

    const NONE = 0;     // not a Tesla, or a Tesla that isn't ours
    const BEACON = 1;   // a Tesla, name not seen (could be ours)
    const OURS = 2;     // advertises our car's name

    // Apple company id (little-endian) + iBeacon type/length + Tesla's UUID.
    const TESLA_BEACON = [0x4c, 0x00, 0x02, 0x15,
        0x74, 0x27, 0x8b, 0xda, 0xb6, 0x44, 0x45, 0x20,
        0x8f, 0x0c, 0x72, 0x0e, 0xaf, 0x05, 0x99, 0x35]b;

    // The local name in raw advertising data (AD types 0x08 short, 0x09 complete), or null.
    function nameIn(raw as ByteArray or Null) as String or Null {
        if (raw == null) {
            return null;
        }
        var r = raw as ByteArray;
        var i = 0;
        while (i + 1 < r.size()) {
            var len = r[i];
            if (len == 0 || i + 1 + len > r.size()) {
                return null;
            }
            var type = r[i + 1];
            if (type == 0x08 || type == 0x09) {
                var s = "";
                for (var j = i + 2; j < i + 1 + len; j++) {
                    var c = r[j];
                    if (c < 0x20 || c > 0x7e) {
                        return null; // a Tesla name is plain ASCII
                    }
                    s += c.toChar().toString();
                }
                return s;
            }
            i += 1 + len;
        }
        return null;
    }

    // True if the raw data holds Tesla's iBeacon.
    function hasTeslaBeacon(raw as ByteArray or Null) as Boolean {
        if (raw == null) {
            return false;
        }
        var r = raw as ByteArray;
        var i = 0;
        while (i + 1 < r.size()) {
            var len = r[i];
            if (len == 0 || i + 1 + len > r.size()) {
                return false;
            }
            if (r[i + 1] == 0xff && len - 1 >= TESLA_BEACON.size()) {
                var match = true;
                for (var j = 0; j < TESLA_BEACON.size() && match; j++) {
                    match = r[i + 2 + j] == TESLA_BEACON[j];
                }
                if (match) {
                    return true;
                }
            }
            i += 1 + len;
        }
        return false;
    }

    // How a scan result relates to our car. `name` is what the system parsed
    // (may be null even when the raw data has it).
    function classify(name as String or Null, raw as ByteArray or Null, ourName as String) as Number {
        var n = name != null ? name : nameIn(raw);
        if (n != null) {
            // A device that names itself is ours only by that name.
            return ourName.equals(n) ? OURS : NONE;
        }
        return hasTeslaBeacon(raw) ? BEACON : NONE;
    }
}
