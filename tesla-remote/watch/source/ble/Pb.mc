import Toybox.Lang;

// Minimal protobuf encoding/decoding: only what Tesla's lock/unlock messages
// need (varints up to 32 bits, fixed32, length-delimited bytes/messages).
class PbWriter {

    var buf as ByteArray = []b;

    function initialize() {
    }

    function varint(v as Number) as PbWriter {
        // Treat v as unsigned 32-bit.
        var x = v;
        for (var i = 0; i < 5; i++) {
            var byte = x & 0x7F;
            x = (x >> 7) & 0x01FFFFFF; // unsigned shift
            if (x == 0) {
                buf.add(byte);
                return self;
            }
            buf.add(byte | 0x80);
        }
        return self;
    }

    function key(field as Number, wire as Number) as PbWriter {
        return varint((field << 3) | wire);
    }

    // Always written, even when 0 (needed for oneof fields like RKEAction=0).
    function uint32(field as Number, v as Number) as PbWriter {
        key(field, 0);
        return varint(v);
    }

    // Skipped when 0 (proto3 default), matching Tesla's encoder.
    function uint32NonZero(field as Number, v as Number) as PbWriter {
        if (v != 0) {
            uint32(field, v);
        }
        return self;
    }

    function fixed32(field as Number, v as Number) as PbWriter {
        key(field, 5);
        buf.add(v & 0xFF);
        buf.add((v >> 8) & 0xFF);
        buf.add((v >> 16) & 0xFF);
        buf.add((v >> 24) & 0xFF);
        return self;
    }

    function bytes(field as Number, b as ByteArray) as PbWriter {
        key(field, 2);
        varint(b.size());
        buf.addAll(b);
        return self;
    }

    function message(field as Number, m as PbWriter) as PbWriter {
        return bytes(field, m.buf);
    }
}

module Pb {

    // Parses one level of a message into {field number => value}. Values are
    // Number (varint, fixed32) or ByteArray (length-delimited). Returns null
    // on malformed input. Repeated fields keep the last value.
    function parse(b as ByteArray) as Dictionary<Number, Number or ByteArray> or Null {
        var out = {} as Dictionary<Number, Number or ByteArray>;
        var i = 0;
        var n = b.size();
        while (i < n) {
            var r = readVarint(b, i);
            if (r == null) {
                return null;
            }
            var keyVal = r[0];
            i = r[1];
            var field = (keyVal >> 3) & 0x1FFFFFFF;
            var wire = keyVal & 7;
            if (wire == 0) {
                var v = readVarint(b, i);
                if (v == null) {
                    return null;
                }
                out[field] = v[0];
                i = v[1];
            } else if (wire == 2) {
                var l = readVarint(b, i);
                if (l == null) {
                    return null;
                }
                var len = l[0];
                i = l[1];
                if (len < 0 || len > n - i) { // (i + len could overflow 32 bits)
                    return null;
                }
                out[field] = b.slice(i, i + len);
                i += len;
            } else if (wire == 5) {
                if (i + 4 > n) {
                    return null;
                }
                out[field] = (b[i] & 0xFF) | ((b[i + 1] & 0xFF) << 8) | ((b[i + 2] & 0xFF) << 16) | ((b[i + 3] & 0xFF) << 24);
                i += 4;
            } else if (wire == 1) {
                if (i + 8 > n) {
                    return null;
                }
                i += 8; // fixed64: not used by us, skip
            } else {
                return null;
            }
        }
        return out;
    }

    // Returns [value, nextIndex] or null. Values above 32 bits are truncated.
    function readVarint(b as ByteArray, at as Number) as Array<Number> or Null {
        var result = 0;
        var shift = 0;
        var i = at;
        while (i < b.size()) {
            var byte = b[i] & 0xFF;
            i++;
            if (shift < 32) {
                result |= (byte & 0x7F) << shift;
            }
            if ((byte & 0x80) == 0) {
                return [result, i];
            }
            shift += 7;
            if (shift > 63) {
                return null;
            }
        }
        return null;
    }

    function getBytes(d as Dictionary<Number, Number or ByteArray> or Null, field as Number) as ByteArray or Null {
        if (d == null) {
            return null;
        }
        var v = d[field];
        return (v instanceof ByteArray) ? v : null;
    }

    function getNumber(d as Dictionary<Number, Number or ByteArray> or Null, field as Number) as Number {
        if (d == null) {
            return 0;
        }
        var v = d[field];
        return (v instanceof Number) ? v : 0;
    }
}
