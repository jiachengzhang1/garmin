import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.Test;

// The watch's real protocol code against the simulator's pretend car
// (source-sim/). The car side is built from the same pieces, so this
// checks the whole conversation fits together; BleTest.mc checks the
// bytes against Tesla's own library.

(:test)
module PCT {
    function freshPretendCar() as PretendCar {
        return new PretendCar(BleVectors.VIN, false); // saves nothing
    }

    function handshake(car as PretendCar, s as TeslaSession, kp as Cryptography.KeyPair, uuid as ByteArray) as String or Null {
        var routing = Bytes.random(16);
        var reply = car.handle(TeslaProto.sessionRequest(TeslaKey.publicRaw(kp), routing, uuid)) as ByteArray;
        return s.acceptSessionInfo(reply, kp, uuid);
    }

    function rke(car as PretendCar, s as TeslaSession, kp as Cryptography.KeyPair, action as Number) as ByteArray {
        return s.command(TeslaProto.rkePlain(action), TeslaKey.publicRaw(kp), Bytes.random(16), Bytes.random(16),
            Bytes.random(12), s.carNow() + 15);
    }
}

(:test)
function pretendCarFullFlow(logger as Logger) as Boolean {
    var car = PCT.freshPretendCar();
    var kp = new Cryptography.KeyPair({ :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 });
    var s = new TeslaSession(BleVectors.VIN);

    // Unknown key: the car says so.
    Test.assert("not_paired".equals(PCT.handshake(car, s, kp, Bytes.random(16))));

    // Add the key (the pretend car skips the key card tap), then it works.
    Test.assert(car.handle(TeslaProto.addKeyRequest(TeslaKey.publicRaw(kp))) == null);
    s = new TeslaSession(BleVectors.VIN);
    Test.assert(PCT.handshake(car, s, kp, Bytes.random(16)) == null);

    // Unlock, then lock; the car checks each and answers encrypted.
    var unlock = PCT.rke(car, s, kp, TeslaProto.RKE_UNLOCK);
    var err = s.checkReply(car.handle(unlock) as ByteArray);
    Test.assertMessage(err == null, "unlock: " + err);
    Test.assert(car.locked == false);
    var lock = PCT.rke(car, s, kp, TeslaProto.RKE_LOCK);
    Test.assert(s.checkReply(car.handle(lock) as ByteArray) == null);
    Test.assert(car.locked == true);

    // Replaying the old unlock is refused, and the car stays locked.
    Test.assert("fault6".equals(s.checkReply(car.handle(unlock) as ByteArray)));
    Test.assert(car.locked == true);

    // A tampered command fails the car's check.
    var bad = PCT.rke(car, s, kp, TeslaProto.RKE_UNLOCK);
    var idx = bad.size() / 2;
    bad[idx] = bad[idx] ^ 1;
    Test.assert(s.checkReply(car.handle(bad) as ByteArray) != null);
    Test.assert(car.locked == true);

    // The read-only status request reports the state.
    var st = car.handle(TeslaProto.statusRequest(Bytes.random(16), Bytes.random(16))) as ByteArray;
    Test.assert(TeslaProto.lockState(st) == true);
    return true;
}

(:test)
function pinnedCarRefusesLookAlike(logger as Logger) as Boolean {
    var kp = new Cryptography.KeyPair({ :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 });
    var pub = TeslaKey.publicRaw(kp);
    var mine = PCT.freshPretendCar();
    mine.handle(TeslaProto.addKeyRequest(pub));
    var s = new TeslaSession(BleVectors.VIN);
    Test.assert(PCT.handshake(mine, s, kp, Bytes.random(16)) == null);
    var pinned = s.carPublic;

    // A look-alike car (same VIN, its own key, even "trusting" our key)
    // signs a valid handshake, but not with our car's key: refused.
    var fake = PCT.freshPretendCar();
    fake.handle(TeslaProto.addKeyRequest(pub));
    var s2 = new TeslaSession(BleVectors.VIN);
    s2.pinnedCar = pinned;
    Test.assert("wrong_car".equals(PCT.handshake(fake, s2, kp, Bytes.random(16))));

    // Our own car still passes with the pin.
    var s3 = new TeslaSession(BleVectors.VIN);
    s3.pinnedCar = pinned;
    Test.assert(PCT.handshake(mine, s3, kp, Bytes.random(16)) == null);
    return true;
}
