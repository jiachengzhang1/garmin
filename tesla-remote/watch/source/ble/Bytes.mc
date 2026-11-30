import Toybox.Lang;
import Toybox.StringUtil;

// Small byte helpers for the Bluetooth key code.
module Bytes {

    function fromHex(s as String) as ByteArray {
        return StringUtil.convertEncodedString(s, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_HEX,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
    }

    function toHex(b as ByteArray) as String {
        return Signer.toHex(b);
    }

    function ascii(s as String) as ByteArray {
        return Signer.utf8(s);
    }

    function reverse(b as ByteArray) as ByteArray {
        var n = b.size();
        var out = new [n]b;
        for (var i = 0; i < n; i++) {
            out[i] = b[n - 1 - i];
        }
        return out;
    }

    function slice(b as ByteArray, from as Number, to as Number) as ByteArray {
        return b.slice(from, to);
    }

    function u32be(v as Number) as ByteArray {
        return [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]b;
    }

    function readU32be(b as ByteArray, at as Number) as Number {
        return ((b[at] & 0xFF) << 24) | ((b[at + 1] & 0xFF) << 16) | ((b[at + 2] & 0xFF) << 8) | (b[at + 3] & 0xFF);
    }

    function equal(a as ByteArray or Null, b as ByteArray or Null) as Boolean {
        if (a == null || b == null) {
            return a == b;
        }
        if (a.size() != b.size()) {
            return false;
        }
        // Constant time: always look at every byte.
        var diff = 0;
        for (var i = 0; i < a.size(); i++) {
            diff |= (a[i] ^ b[i]);
        }
        return diff == 0;
    }

    function random(n as Number) as ByteArray {
        return Toybox.Cryptography.randomBytes(n);
    }
}
