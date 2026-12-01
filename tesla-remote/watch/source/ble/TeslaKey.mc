import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;

// The watch's own Tesla key (P-256), used ONLY for Bluetooth lock/unlock.
// The private key is created on the watch and never leaves it. Garmin keeps
// key bytes little-endian (reversed); Tesla uses big-endian, so we convert.
module TeslaKey {

    const STORAGE_KEY = "bleKey";

    function exists() as Boolean {
        return Storage.getValue(STORAGE_KEY) instanceof ByteArray;
    }

    // Load the key pair, creating (and saving) one the first time.
    function loadOrCreate() as Cryptography.KeyPair {
        var saved = Storage.getValue(STORAGE_KEY);
        if (saved instanceof ByteArray) {
            return fromPrivateLE(saved);
        }
        var kp = new Cryptography.KeyPair({ :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 });
        Storage.setValue(STORAGE_KEY, kp.getPrivateKey().getBytes());
        return kp;
    }

    function forget() as Void {
        Storage.deleteValue(STORAGE_KEY);
    }

    function fromPrivateLE(privLE as ByteArray) as Cryptography.KeyPair {
        return new Cryptography.KeyPair({
            :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1,
            :privateKey => privLE
        });
    }

    // Uncompressed public key as Tesla expects: 04 || X || Y (big-endian).
    function publicRaw(kp as Cryptography.KeyPair) as ByteArray {
        var le = kp.getPublicKey().getBytes() as ByteArray; // X then Y, each 32 bytes little-endian
        var out = [0x04]b;
        out.addAll(Bytes.reverse(le.slice(0, 32)));
        out.addAll(Bytes.reverse(le.slice(32, 64)));
        return out;
    }

    // Session key K = SHA1(shared X, big-endian)[0:16], per Tesla's protocol.
    // Garmin's type stubs declare createPublicKey's first argument as a hash
    // algorithm; the real API takes the key-pair algorithm (see SDK docs).
    function carKey(le as ByteArray) as Cryptography.Key {
        return Cryptography.createPublicKey(
            (Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 as Number) as Cryptography.HashAlgorithm, le);
    }

    function sessionKey(kp as Cryptography.KeyPair, carPublicRaw as ByteArray) as ByteArray or Null {
        if (carPublicRaw.size() != 65 || carPublicRaw[0] != 0x04) {
            return null;
        }
        var le = Bytes.reverse(carPublicRaw.slice(1, 33));
        le.addAll(Bytes.reverse(carPublicRaw.slice(33, 65)));
        var sharedLE = null;
        try {
            var ka = new Cryptography.KeyAgreement({
                :protocol => Cryptography.KEY_AGREEMENT_ECDH,
                :privateKey => kp.getPrivateKey()
            });
            ka.addKey(carKey(le));
            sharedLE = ka.generateSecret() as ByteArray;
        } catch (e) {
            return null; // not a valid P-256 point: refuse, don't crash
        }
        var sha1 = new Cryptography.Hash({ :algorithm => Cryptography.HASH_SHA1 });
        sha1.update(Bytes.reverse(sharedLE as ByteArray));
        return sha1.digest().slice(0, 16);
    }

    // For tests: the raw shared X (big-endian).
    function sharedX(kp as Cryptography.KeyPair, carPublicRaw as ByteArray) as ByteArray {
        var le = Bytes.reverse(carPublicRaw.slice(1, 33));
        le.addAll(Bytes.reverse(carPublicRaw.slice(33, 65)));
        var ka = new Cryptography.KeyAgreement({
            :protocol => Cryptography.KEY_AGREEMENT_ECDH,
            :privateKey => kp.getPrivateKey()
        });
        ka.addKey(carKey(le));
        return Bytes.reverse(ka.generateSecret() as ByteArray);
    }
}
