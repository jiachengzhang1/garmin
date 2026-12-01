import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.System;

// Tesla vehicle-command protocol, the parts needed for Bluetooth lock/unlock
// with the car's security controller (VCSEC). Mirrors Tesla's Go library
// (github.com/teslamotors/vehicle-command) field by field; verified in
// test/BleTest.mc against bytes from server/cmd/blevectors.
module TeslaProto {

    const DOMAIN_VCSEC = 2;
    const FLAG_ENCRYPT_RESPONSE = 2;        // 1 << Flags.FLAG_ENCRYPT_RESPONSE
    const SIG_AES_GCM_PERSONALIZED = 5;
    const SIG_HMAC = 6;
    const SIG_AES_GCM_RESPONSE = 9;
    const TAG_SIGNATURE_TYPE = 0;
    const TAG_DOMAIN = 1;
    const TAG_PERSONALIZATION = 2;
    const TAG_EPOCH = 3;
    const TAG_EXPIRES_AT = 4;

    // How far the car-clock anchor may be moved back to the reply's first
    // chunk. Honest: a 177-byte reply at ~1 chunk/s is ~8-9 s. The framing
    // isn't authenticated, so a relay could fake an early first chunk; the
    // cap bounds that: a held command stays valid at most 15 + 10 = 25 s.
    const MAX_CLOCK_SHIFT_MS = 10000;

    function clockShift(lagMs as Number) as Number {
        if (lagMs <= 0) {
            return 0;
        }
        return lagMs > MAX_CLOCK_SHIFT_MS ? MAX_CLOCK_SHIFT_MS : lagMs;
    }
    const TAG_COUNTER = 5;
    const TAG_CHALLENGE = 6;
    const TAG_FLAGS = 7;
    const TAG_REQUEST_HASH = 8;
    const TAG_FAULT = 9;
    const RKE_UNLOCK = 0;
    const RKE_LOCK = 1;
    const ROLE_DRIVER = 3;

    // --- metadata (the signed "who/what/when" fields) ---

    class Meta {
        var buf as ByteArray = []b;
        function initialize() {
        }
        function add(tag as Number, v as ByteArray) as Meta {
            buf.add(tag);
            buf.add(v.size());
            buf.addAll(v);
            return self;
        }
        function addU32(tag as Number, v as Number) as Meta {
            return add(tag, Bytes.u32be(v));
        }
        function finish() as ByteArray {
            var out = buf.slice(0, null);
            out.add(0xFF);
            return out;
        }
    }

    function sha256(b as ByteArray) as ByteArray {
        var h = new Cryptography.Hash({ :algorithm => Cryptography.HASH_SHA256 });
        h.update(b);
        return h.digest();
    }

    function hmac(key as ByteArray, data as ByteArray) as ByteArray {
        var m = new Cryptography.HashBasedMessageAuthenticationCode({ :algorithm => Cryptography.HASH_SHA256, :key => key });
        m.update(data);
        return m.digest();
    }

    // --- message pieces ---

    function destinationDomain(domain as Number) as PbWriter {
        return new PbWriter().uint32(1, domain);
    }

    function destinationAddress(addr as ByteArray) as PbWriter {
        return new PbWriter().bytes(2, addr);
    }

    // Handshake: "here is my public key, tell me your session details".
    function sessionRequest(pubRaw as ByteArray, routing as ByteArray, uuid as ByteArray) as ByteArray {
        var req = new PbWriter().bytes(1, pubRaw).bytes(2, uuid);
        return new PbWriter()
            .message(6, destinationDomain(DOMAIN_VCSEC))
            .message(7, destinationAddress(routing))
            .bytes(51, uuid)
            .message(14, req)
            .buf;
    }

    // Add-key request, sent raw. The car then waits for a key-card tap.
    function addKeyRequest(pubRaw as ByteArray) as ByteArray {
        var perm = new PbWriter()
            .message(1, new PbWriter().bytes(1, pubRaw))
            .uint32(4, ROLE_DRIVER);
        var whitelistOp = new PbWriter()
            .message(6, new PbWriter())   // metadataForKey { keyFormFactor = UNKNOWN }
            .message(5, perm);            // addKeyToWhitelistAndAddPermissions
        var unsigned = new PbWriter().message(16, whitelistOp);
        var signed = new PbWriter().bytes(2, unsigned.buf).uint32(3, 2); // SIGNATURE_TYPE_PRESENT_KEY
        return new PbWriter().message(1, signed).buf;
    }

    // The name the car advertises over Bluetooth: "S" + hex(SHA1(VIN)[0:8]) + "C".
    function localName(vin as String) as String {
        var h = new Cryptography.Hash({ :algorithm => Cryptography.HASH_SHA1 });
        h.update(Bytes.ascii(vin));
        return "S" + Bytes.toHex(h.digest().slice(0, 8)) + "C";
    }

    // Read-only lock-state request, UNSIGNED (as Tesla's body-controller-state).
    // UnsignedMessage{ InformationRequest{ type = GET_STATUS (0) } } = 0a 00.
    function statusRequest(routing as ByteArray, uuid as ByteArray) as ByteArray {
        return new PbWriter()
            .message(6, destinationDomain(DOMAIN_VCSEC))
            .message(7, destinationAddress(routing))
            .bytes(51, uuid)
            .bytes(10, [0x0a, 0x00]b)
            .buf;
    }

    // From a status reply: true = locked, false = unlocked, null = not a status reply.
    // The reply is unsigned, so it only ever changes what the screen SHOWS.
    function lockState(reply as ByteArray) as Boolean or Null {
        var msg = Pb.parse(reply);
        var payload = Pb.getBytes(msg, 10);
        if (payload == null) {
            return null;
        }
        var vs = Pb.getBytes(Pb.parse(payload), 1); // FromVCSECMessage.vehicleStatus
        if (vs == null) {
            return null;
        }
        // VehicleLockState: 0 unlocked, 1 locked, 2 internal locked, 3 selective unlocked
        var st = Pb.getNumber(Pb.parse(vs), 2);
        return st == 1 || st == 2;
    }

    function rkePlain(action as Number) as ByteArray {
        return new PbWriter().uint32(2, action).buf; // UnsignedMessage.RKEAction
    }
}

// Session with the car's security controller, from one handshake.
class TeslaSession {

    var vin as ByteArray;
    var key as ByteArray = []b;       // K (16 bytes)
    var epoch as ByteArray = []b;
    var counter as Number = 0;
    var clockTime as Number = 0;
    var clockAtMs as Number = 0;      // System.getTimer() when clockTime was received
    var carPublic as ByteArray = []b;
    var lastRequestTag as ByteArray = []b;
    var notPaired as Boolean = false; // car says this key isn't on its list
    // The car's public key saved at setup (in the car). Once set, a handshake
    // from any other key is refused: a look-alike "car" can sign its own
    // handshake, but not with YOUR car's key.
    var pinnedCar as ByteArray or Null = null;

    function initialize(vin as String) {
        self.vin = Bytes.ascii(vin);
    }

    // Checks the car's handshake reply. Returns null on success, else an error code string.
    function acceptSessionInfo(reply as ByteArray, kp as Cryptography.KeyPair, uuid as ByteArray) as String or Null {
        notPaired = false;
        var msg = Pb.parse(reply);
        if (msg == null) {
            return "decode";
        }
        var reqUuid = Pb.getBytes(msg, 50);
        if (reqUuid != null && !Bytes.equal(reqUuid, uuid)) {
            return "uuid";
        }
        var status = Pb.parse(Pb.getBytes(msg, 12) != null ? Pb.getBytes(msg, 12) as ByteArray : []b);
        var fault = Pb.getNumber(status, 2);
        if (fault != 0) {
            return "fault" + fault.toString();
        }
        var encodedInfo = Pb.getBytes(msg, 15);
        var sigData = Pb.parse(Pb.getBytes(msg, 13) != null ? Pb.getBytes(msg, 13) as ByteArray : []b);
        var tagMsg = Pb.parse(Pb.getBytes(sigData, 6) != null ? Pb.getBytes(sigData, 6) as ByteArray : []b);
        var tag = Pb.getBytes(tagMsg, 1);
        if (encodedInfo == null || tag == null) {
            return "missing";
        }
        var info = Pb.parse(encodedInfo);
        var saysNotPaired = Pb.getNumber(info, 5) == 1; // SESSION_INFO_STATUS_KEY_NOT_ON_WHITELIST
        var pub = Pb.getBytes(info, 2);
        if (pub == null) {
            return saysNotPaired ? "not_paired_unverified" : "missing";
        }
        // Not your car? Stop before doing any key math with its key.
        if (pinnedCar != null && !Bytes.equal(pinnedCar as ByteArray, pub)) {
            return "wrong_car";
        }
        var k = TeslaKey.sessionKey(kp, pub);
        if (k == null) {
            return "key";
        }
        // Verify the car's signature over the session info before trusting it.
        var infoKey = TeslaProto.hmac(k, Bytes.ascii("session info"));
        var meta = new TeslaProto.Meta()
            .add(TeslaProto.TAG_SIGNATURE_TYPE, [TeslaProto.SIG_HMAC]b)
            .add(TeslaProto.TAG_PERSONALIZATION, vin)
            .add(TeslaProto.TAG_CHALLENGE, uuid)
            .finish();
        meta.addAll(encodedInfo);
        if (!Bytes.equal(TeslaProto.hmac(infoKey, meta), tag)) {
            // An unsigned "not paired" may only inform, never reset your setup.
            return saysNotPaired ? "not_paired_unverified" : "bad_signature";
        }
        if (saysNotPaired) {
            notPaired = true; // the car signed it: this key really isn't on its list
            return "not_paired";
        }
        key = k;
        carPublic = pub;
        counter = Pb.getNumber(info, 1);
        var e = Pb.getBytes(info, 3);
        epoch = e != null ? e : []b;
        clockTime = Pb.getNumber(info, 4);
        clockAtMs = System.getTimer();
        return null;
    }

    // Car-clock time now, in seconds.
    function carNow() as Number {
        return clockTime + (System.getTimer() - clockAtMs) / 1000;
    }

    // Builds an encrypted, signed command. nonce/routing/uuid are random in
    // normal use; tests pass fixed ones.
    function command(plain as ByteArray, pubRaw as ByteArray, routing as ByteArray, uuid as ByteArray,
                     nonce as ByteArray, expiresAt as Number) as ByteArray {
        counter += 1;
        var flags = TeslaProto.FLAG_ENCRYPT_RESPONSE;
        var meta = new TeslaProto.Meta()
            .add(TeslaProto.TAG_SIGNATURE_TYPE, [TeslaProto.SIG_AES_GCM_PERSONALIZED]b)
            .add(TeslaProto.TAG_DOMAIN, [TeslaProto.DOMAIN_VCSEC]b)
            .add(TeslaProto.TAG_PERSONALIZATION, vin)
            .add(TeslaProto.TAG_EPOCH, epoch)
            .addU32(TeslaProto.TAG_EXPIRES_AT, expiresAt)
            .addU32(TeslaProto.TAG_COUNTER, counter)
            .addU32(TeslaProto.TAG_FLAGS, flags)
            .finish();
        var sealed = new AesGcm(key).seal(nonce, plain, TeslaProto.sha256(meta));
        lastRequestTag = sealed[1];
        var gcm = new PbWriter()
            .bytes(1, epoch)
            .bytes(2, nonce)
            .uint32NonZero(3, counter)
            .fixed32(4, expiresAt)
            .bytes(5, sealed[1]);
        var sig = new PbWriter()
            .message(1, new PbWriter().bytes(1, pubRaw))
            .message(5, gcm);
        return new PbWriter()
            .message(6, TeslaProto.destinationDomain(TeslaProto.DOMAIN_VCSEC))
            .message(7, TeslaProto.destinationAddress(routing))
            .bytes(51, uuid)
            .uint32NonZero(52, flags)
            .bytes(10, sealed[0])
            .message(13, sig)
            .buf;
    }

    // Reads the car's reply to a command, the way Tesla's library does
    // (pkg/vehicle/vcsec.go unmarshalVCSECResponse + executeRKEAction).
    // Returns null ONLY when the car provably finished it: the reply is
    // encrypted with this session's key, bound to our request, has no fault,
    // no busy/error status, no refusal and no pending commandStatus.
    // Other results:
    //   "accepted"    signed commandStatus OK: the car took it; its final reply follows
    //   "busy"        the car (waking up) asks to try again: send a fresh command
    //   "unconfirmed" unsigned, anything else: proves nothing, keep waiting
    //   "nominalN"    signed refusal, N = GenericError (2 a door is open, 5 not in Park, ...)
    //   "rejected", "faultN", "bad_signature", "missing", "decode"
    // Anything unsigned can only ever mean "unconfirmed" or "busy": a nearby
    // relay could fake it, so it must never show "Done" (or "Failed").
    function checkReply(reply as ByteArray) as String or Null {
        var msg = Pb.parse(reply);
        if (msg == null) {
            return "decode";
        }
        // RoutableMessage.signedMessageStatus(12): operation_status(1) 0 OK, 1 WAIT, 2 ERROR; fault(2).
        var status = Pb.parse(Pb.getBytes(msg, 12) != null ? Pb.getBytes(msg, 12) as ByteArray : []b);
        var op = Pb.getNumber(status, 1);
        var fault = Pb.getNumber(status, 2);
        var busy = fault == 1 || op == 1; // MESSAGEFAULT_ERROR_BUSY or OPERATIONSTATUS_WAIT
        var sigData = Pb.parse(Pb.getBytes(msg, 13) != null ? Pb.getBytes(msg, 13) as ByteArray : []b);
        var respSig = Pb.getBytes(sigData, 9);
        if (respSig == null) {
            // Unsigned. We asked for an encrypted reply (FLAG_ENCRYPT_RESPONSE),
            // so this can't confirm (or refute) anything. A busy hint is safe
            // to act on: it only makes us send a fresh, signed command.
            return busy ? "busy" : "unconfirmed";
        }
        // An empty encrypted payload is left out of the message entirely.
        var payload = Pb.getBytes(msg, 10);
        if (payload == null) {
            payload = []b;
        }
        var r = Pb.parse(respSig);
        var nonce = Pb.getBytes(r, 1);
        var tag = Pb.getBytes(r, 3);
        if (nonce == null || tag == null || (nonce as ByteArray).size() != 12 || (tag as ByteArray).size() != 16) {
            return "missing";
        }
        var reqHash = [TeslaProto.SIG_AES_GCM_PERSONALIZED]b;
        reqHash.addAll(lastRequestTag);
        var meta = new TeslaProto.Meta()
            .add(TeslaProto.TAG_SIGNATURE_TYPE, [TeslaProto.SIG_AES_GCM_RESPONSE]b)
            .add(TeslaProto.TAG_DOMAIN, [TeslaProto.DOMAIN_VCSEC]b)
            .add(TeslaProto.TAG_PERSONALIZATION, vin)
            .addU32(TeslaProto.TAG_COUNTER, Pb.getNumber(r, 2))
            .addU32(TeslaProto.TAG_FLAGS, Pb.getNumber(msg, 52))
            .add(TeslaProto.TAG_REQUEST_HASH, reqHash)
            .addU32(TeslaProto.TAG_FAULT, fault)
            .finish();
        var plain = new AesGcm(key).open(nonce as ByteArray, payload as ByteArray, TeslaProto.sha256(meta), tag as ByteArray);
        if (plain == null) {
            return "bad_signature";
        }
        // Signed from here on: the fault and status are the car's own.
        if (busy) {
            return "busy";
        }
        if (fault != 0) {
            return "fault" + fault.toString();
        }
        if (op == 2) {
            return "rejected";
        }
        var from = Pb.parse(plain as ByteArray);
        if (from == null) {
            return "decode";
        }
        // FromVCSECMessage.nominalError(46).genericError(1): authenticated, but the car can't.
        var nominal = Pb.getBytes(from, 46);
        if (nominal != null) {
            return "nominal" + Pb.getNumber(Pb.parse(nominal as ByteArray), 1).toString();
        }
        // FromVCSECMessage.commandStatus(4).operationStatus(1): 0 OK, 1 WAIT, 2 ERROR.
        var cmdStatus = Pb.getBytes(from, 4);
        if (cmdStatus != null) {
            var cop = Pb.getNumber(Pb.parse(cmdStatus as ByteArray), 1);
            if (cop == 2) {
                return "rejected";
            }
            return cop == 1 ? "busy" : "accepted";
        }
        return null; // the final reply: done
    }
}
