import Toybox.Cryptography;
import Toybox.Lang;

// AES-128-GCM built from the AES block cipher Garmin provides (NIST SP 800-38D).
// Garmin has AES-ECB but not GCM, and Tesla's Bluetooth protocol requires GCM.
// Only small messages are processed (a lock/unlock is a few dozen bytes).
class AesGcm {

    private var _aes as Cryptography.Cipher;
    private var _h as Array<Number>; // hash subkey H as 4 big-endian 32-bit words

    function initialize(key as ByteArray) {
        _aes = new Cryptography.Cipher({
            :algorithm => Cryptography.CIPHER_AES128,
            :mode => Cryptography.MODE_ECB,
            :key => key
        });
        _h = AesGcm.toWords(block(new [16]b), 0);
    }

    function block(b as ByteArray) as ByteArray {
        return _aes.encrypt(b);
    }

    // Returns [ciphertext, tag(16)].
    function seal(nonce as ByteArray, plain as ByteArray, aad as ByteArray) as Array<ByteArray> {
        var ct = ctr(nonce, plain);
        return [ct, tag(nonce, ct, aad)];
    }

    // Returns the plaintext, or null if the tag doesn't match (tampered/wrong key).
    function open(nonce as ByteArray, ct as ByteArray, aad as ByteArray, expectedTag as ByteArray) as ByteArray or Null {
        if (nonce.size() != 12 || expectedTag.size() != 16) {
            return null;
        }
        if (!Bytes.equal(tag(nonce, ct, aad), expectedTag)) {
            return null;
        }
        return ctr(nonce, ct);
    }

    private function j0(nonce as ByteArray) as ByteArray {
        var j = new [16]b;
        for (var i = 0; i < 12; i++) {
            j[i] = nonce[i];
        }
        j[15] = 1;
        return j;
    }

    private function ctr(nonce as ByteArray, input as ByteArray) as ByteArray {
        var counter = j0(nonce);
        var out = new [input.size()]b;
        var pos = 0;
        while (pos < input.size()) {
            inc32(counter);
            var ks = block(counter);
            for (var i = 0; i < 16 && pos + i < input.size(); i++) {
                out[pos + i] = input[pos + i] ^ ks[i];
            }
            pos += 16;
        }
        return out;
    }

    private function inc32(c as ByteArray) as Void {
        for (var i = 15; i >= 12; i--) {
            c[i] = (c[i] + 1) & 0xFF;
            if (c[i] != 0) {
                return;
            }
        }
    }

    private function tag(nonce as ByteArray, ct as ByteArray, aad as ByteArray) as ByteArray {
        var y = [0, 0, 0, 0];
        y = absorb(y, aad);
        y = absorb(y, ct);
        // Length block: bit lengths of AAD and ciphertext (64-bit each).
        var lens = new [16]b;
        var aBits = aad.size() * 8;
        var cBits = ct.size() * 8;
        for (var i = 0; i < 4; i++) {
            lens[7 - i] = (aBits >> (8 * i)) & 0xFF;
            lens[15 - i] = (cBits >> (8 * i)) & 0xFF;
        }
        y = mulH(xorWords(y, AesGcm.toWords(lens, 0)));
        var s = AesGcm.fromWords(y);
        var ek = block(j0(nonce));
        var t = new [16]b;
        for (var i = 0; i < 16; i++) {
            t[i] = s[i] ^ ek[i];
        }
        return t;
    }

    private function absorb(y as Array<Number>, data as ByteArray) as Array<Number> {
        var pos = 0;
        while (pos < data.size()) {
            var blk = new [16]b;
            for (var i = 0; i < 16 && pos + i < data.size(); i++) {
                blk[i] = data[pos + i];
            }
            y = mulH(xorWords(y, AesGcm.toWords(blk, 0)));
            pos += 16;
        }
        return y;
    }

    private function xorWords(a as Array<Number>, b as Array<Number>) as Array<Number> {
        return [a[0] ^ b[0], a[1] ^ b[1], a[2] ^ b[2], a[3] ^ b[3]];
    }

    // Multiply x by H in GF(2^128) (bitwise algorithm from SP 800-38D, 6.3).
    private function mulH(x as Array<Number>) as Array<Number> {
        var z0 = 0;
        var z1 = 0;
        var z2 = 0;
        var z3 = 0;
        var v0 = _h[0];
        var v1 = _h[1];
        var v2 = _h[2];
        var v3 = _h[3];
        for (var i = 0; i < 128; i++) {
            var w = x[i / 32];
            if (((w >> (31 - (i % 32))) & 1) == 1) {
                z0 ^= v0;
                z1 ^= v1;
                z2 ^= v2;
                z3 ^= v3;
            }
            var lsb = v3 & 1;
            // V >>= 1 across the four words (unsigned shifts).
            v3 = ((v3 >> 1) & 0x7FFFFFFF) | ((v2 & 1) << 31);
            v2 = ((v2 >> 1) & 0x7FFFFFFF) | ((v1 & 1) << 31);
            v1 = ((v1 >> 1) & 0x7FFFFFFF) | ((v0 & 1) << 31);
            v0 = (v0 >> 1) & 0x7FFFFFFF;
            if (lsb == 1) {
                v0 ^= -0x1F000000; // 0xE1000000 as a signed 32-bit Number (the GCM constant R)
            }
        }
        return [z0, z1, z2, z3];
    }

    static function toWords(b as ByteArray, at as Number) as Array<Number> {
        return [Bytes.readU32be(b, at), Bytes.readU32be(b, at + 4), Bytes.readU32be(b, at + 8), Bytes.readU32be(b, at + 12)];
    }

    static function fromWords(w as Array<Number>) as ByteArray {
        var out = []b;
        for (var i = 0; i < 4; i++) {
            out.addAll(Bytes.u32be(w[i]));
        }
        return out;
    }
}
