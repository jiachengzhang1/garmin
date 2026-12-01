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

    // Unknown key: the car says so (unsigned, so it only informs; see BleKey).
    Test.assert("not_paired_unverified".equals(PCT.handshake(car, s, kp, Bytes.random(16))));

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

    // Replaying the old unlock is refused (the pretend car's fault is unsigned,
    // so the watch just keeps waiting), and the car stays locked.
    Test.assert("unconfirmed".equals(s.checkReply(car.handle(unlock) as ByteArray)));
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

// Review finding M1: a relay between watch and car drops the Lock command and
// answers itself. Only the car's signed, encrypted reply may count as "done".
(:test)
function forgedRepliesNeverCountAsDone(logger as Logger) as Boolean {
    var car = PCT.freshPretendCar();
    var kp = new Cryptography.KeyPair({ :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 });
    car.handle(TeslaProto.addKeyRequest(TeslaKey.publicRaw(kp)));
    var s = new TeslaSession(BleVectors.VIN);
    Test.assert(PCT.handshake(car, s, kp, Bytes.random(16)) == null);
    var uuid = Bytes.random(16);
    s.command(TeslaProto.rkePlain(TeslaProto.RKE_LOCK), TeslaKey.publicRaw(kp), Bytes.random(16), uuid,
        Bytes.random(12), s.carNow() + 15); // sent... and "lost" by the relay

    // 1. Bare reply with only our request id (copied from our own message).
    var bare = new PbWriter().bytes(50, uuid).buf;
    Test.assert("unconfirmed".equals(s.checkReply(bare)));

    // 2. A plaintext "commandStatus OK" with no car signature.
    var okPlain = new PbWriter().message(4, new PbWriter().uint32(1, 0)).buf;
    var fake = new PbWriter().bytes(50, uuid).bytes(10, okPlain).buf;
    Test.assert("unconfirmed".equals(s.checkReply(fake)));

    // 3. A forged "signed" reply with a made-up tag.
    var sig = new PbWriter().message(9, new PbWriter().bytes(1, Bytes.random(12)).uint32(2, 99).bytes(3, Bytes.random(16)));
    var forged = new PbWriter().bytes(50, uuid).bytes(10, Bytes.random(8)).message(13, sig).buf;
    Test.assert("bad_signature".equals(s.checkReply(forged)));

    // 4. An unsigned error proves nothing either way: keep waiting (a relay
    //    could forward the command and then fake a refusal).
    var err = new PbWriter().bytes(50, uuid).message(12, new PbWriter().uint32(2, 6)).buf;
    Test.assert("unconfirmed".equals(s.checkReply(err)));
    // 5. An unsigned "busy" may only make us send a fresh signed command.
    var busy = new PbWriter().bytes(50, uuid).message(12, new PbWriter().uint32(1, 2).uint32(2, 1)).buf;
    Test.assert("busy".equals(s.checkReply(busy)));
    return true;
}
