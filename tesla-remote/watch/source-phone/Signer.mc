import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.Time;

// Signs every request so the server knows it came from this paired watch.
// Must match server/internal/auth exactly:
//   canonical = "TR1\n" + METHOD + "\n" + PATH + "\n" + TS + "\n" + NONCE + "\n" + DEVICE + "\n" + hex(sha256(payload))
//   signature = base64(HMAC-SHA256(secret, canonical))
module Signer {

    // (Hex and UTF-8 live in Bytes, shared with the Bluetooth key.)
    function toHex(b as ByteArray) as String {
        return Bytes.toHex(b);
    }

    function utf8(s as String) as ByteArray {
        return Bytes.ascii(s);
    }

    function fromBase64(s as String) as ByteArray {
        return StringUtil.convertEncodedString(s, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
    }

    function toBase64(b as ByteArray) as String {
        return StringUtil.convertEncodedString(b, {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_BASE64
        }) as String;
    }

    function sha256Hex(s as String) as String {
        var h = new Cryptography.Hash({ :algorithm => Cryptography.HASH_SHA256 });
        if (s.length() > 0) {
            h.update(utf8(s));
        }
        return toHex(h.digest());
    }

    function canonical(method as String, path as String, ts as Number, nonce as String,
                       deviceId as String, payload as String) as String {
        return "TR1\n" + method + "\n" + path + "\n" + ts.toString() + "\n" + nonce + "\n" +
               deviceId + "\n" + sha256Hex(payload);
    }

    function signWith(secret as ByteArray, canon as String) as String {
        var mac = new Cryptography.HashBasedMessageAuthenticationCode({
            :algorithm => Cryptography.HASH_SHA256,
            :key => secret
        });
        mac.update(utf8(canon));
        return toBase64(mac.digest());
    }

    // Auth headers for a request, or null if the watch isn't paired.
    function headers(method as String, path as String, payload as String) as Dictionary<String, String> or Null {
        var dev = Storage.getValue("deviceId");
        var secret = Storage.getValue("secret");
        if (!(dev instanceof String) || !(secret instanceof String)) {
            return null;
        }
        var ts = Time.now().value();
        var nonce = toHex(Cryptography.randomBytes(16));
        var sig = signWith(fromBase64(secret), canonical(method, path, ts, nonce, dev, payload));
        return {
            "X-Device-Id" => dev,
            "X-Timestamp" => ts.toString(),
            "X-Nonce" => nonce,
            "X-Signature" => sig
        };
    }
}
