import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;

// SIMULATOR ONLY (sim.jungle). Never part of the watch build (monkey.jungle
// uses source-real/ instead), so a real watch can't talk to a pretend car.
//
// A pretend Tesla door controller that speaks the real protocol: it signs
// its handshake, decrypts and checks each command, and encrypts its replies,
// using the same code paths as the watch. It "finds" the car after 1.5 s;
// the key card tap is pretended (add-key is accepted at once).
function newCarLink(onReady as LinkReady, onMessage as LinkMessage, onError as LinkError) as CarLink {
    return new PretendCarLink(onReady, onMessage, onError);
}

class PretendCarLink {

    const FIND_MS = 1500;
    const REPLY_MS = 300;

    private var _onReady as LinkReady;
    private var _onMessage as LinkMessage;
    private var _open as Boolean = false;
    private var _timer as Later or Null = null;
    private var _outbox as Array<ByteArray> = [];
    private var _inbox as Array<ByteArray> = [];
    private var _onSent as LinkReady or Null = null;

    function initialize(onReady as LinkReady, onMessage as LinkMessage, onError as LinkError) {
        _onReady = onReady;
        _onMessage = onMessage; // (the pretend car never fails the link)
    }

    function start(localName as String, nearOnly as Boolean) as Void {
        _open = true;
        after(FIND_MS, method(:onFound));
    }

    function onFound() as Void {
        _inbox = [] as Array<ByteArray>; // (a fresh link: nothing left over from the last one)
        _timer = null;
        if (_open) {
            _onReady.invoke();
        }
    }

    // The car works on a message in its own step (as a real car does, on its
    // own chip): the watch's crypto and the car's never add up in one watch
    // event, or slower watches' watchdog would trip on the car's share.
    function send(message as ByteArray) as Void {
        if (!_open) {
            return;
        }
        _inbox.add(message);
        after(REPLY_MS, method(:carTurn));
    }

    function carTurn() as Void {
        _timer = null;
        while (_open && _inbox.size() > 0) {
            var m = _inbox[0];
            _inbox = _inbox.slice(1, null);
            var reply = pretendCar().handle(m);
            if (reply != null) {
                _outbox.add(reply as ByteArray);
            }
        }
        after(REPLY_MS, method(:deliver));
    }

    function sendThen(message as ByteArray, onSent as LinkReady) as Void {
        _onSent = onSent;
        send(message);
    }

    function deliver() as Void {
        _timer = null;
        if (!_open) {
            return;
        }
        if (_onSent != null) {
            var cb = _onSent as LinkReady;
            _onSent = null;
            cb.invoke();
        }
        while (_open && _outbox.size() > 0) {
            var m = _outbox[0];
            _outbox = _outbox.slice(1, null);
            _onMessage.invoke(m);
        }
    }

    function found() as Boolean {
        return _open;
    }

    // One pretend car, found by name.
    function tryAnother() as Boolean {
        return false;
    }

    function active() as Boolean {
        return false;
    }

    function messageStartedAt() as Number {
        return System.getTimer(); // replies arrive in one piece
    }

    function close() as Void {
        _open = false;
        _outbox = [];
        _onSent = null;
        if (_timer != null) {
            (_timer as Later).stop();
            _timer = null;
        }
    }

    private function after(ms as Number, cb as Method() as Void) as Void {
        if (_timer != null) {
            (_timer as Later).stop();
        }
        _timer = new Later();
        (_timer as Later).start(cb, ms, false);
    }
}

var gPretendCar as PretendCar or Null = null;

function pretendCar() as PretendCar {
    if (gPretendCar == null) {
        var vin = BleKeyStore.vin();
        gPretendCar = new PretendCar(vin != null ? vin as String : "5YJ30123456789ABC", true);
    }
    return gPretendCar as PretendCar;
}

// The car's side of the protocol. handle() takes one message from the watch
// and returns the car's reply (or null). Pure enough to unit-test.
class PretendCar {

    var locked as Boolean = true;
    var keys as Array<ByteArray> = [];    // public keys the car trusts
    private var _vin as ByteArray;
    private var _kp as Cryptography.KeyPair;
    private var _epoch as ByteArray;
    private var _counter as Number = 1;
    private var _lastCounter as Dictionary<String, Number> = {};
    private var _startMs as Number;
    private var _persist as Boolean;

    // persist: remember its own key, trusted keys and lock state between app
    // launches, like a real car (unit tests pass false and leave nothing behind).
    function initialize(vin as String, persist as Boolean) {
        _vin = Bytes.ascii(vin);
        _persist = persist;
        _epoch = Bytes.random(16);
        _startMs = System.getTimer();
        var savedKey = persist ? Storage.getValue("pretendCarKey") : null;
        if (savedKey instanceof ByteArray) {
            _kp = TeslaKey.fromPrivateLE(savedKey);
        } else {
            _kp = new Cryptography.KeyPair({ :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 });
            if (persist) {
                Storage.setValue("pretendCarKey", _kp.getPrivateKey().getBytes());
            }
        }
        var saved = persist ? Storage.getValue("pretendKeys") : null;
        if (saved instanceof Array) {
            keys = saved as Array<ByteArray>;
        }
        var lk = persist ? Storage.getValue("pretendLocked") : null;
        if (lk instanceof Boolean) {
            locked = lk;
        }
    }

    function clock() as Number {
        return 1000 + (System.getTimer() - _startMs) / 1000;
    }

    private function trusts(pub as ByteArray) as Boolean {
        for (var i = 0; i < keys.size(); i++) {
            if (Bytes.equal(keys[i], pub)) {
                return true;
            }
        }
        return false;
    }

    function handle(message as ByteArray) as ByteArray or Null {
        var msg = Pb.parse(message);
        if (msg == null) {
            return null;
        }
        if (Pb.getBytes(msg, 14) != null) {
            return sessionInfo(msg);
        }
        if (Pb.getBytes(msg, 6) == null && Pb.getBytes(msg, 1) != null) {
            addKey(msg);
            return null;
        }
        var payload = Pb.getBytes(msg, 10);
        if (payload == null) {
            return null;
        }
        if (Pb.getBytes(msg, 13) == null) {
            return status(msg); // unsigned: only the read-only status request is answered
        }
        return command(msg, payload as ByteArray);
    }

    private function routingOf(msg as Dictionary<Number, Number or ByteArray>) as ByteArray {
        var from = Pb.getBytes(msg, 7);
        var addr = Pb.getBytes(Pb.parse(from != null ? from as ByteArray : []b), 2);
        return addr != null ? addr as ByteArray : []b;
    }

    // RoutableMessage from the car back to the watch's routing address.
    private function reply(msg as Dictionary<Number, Number or ByteArray>) as PbWriter {
        return new PbWriter()
            .message(6, TeslaProto.destinationAddress(routingOf(msg)))
            .message(7, TeslaProto.destinationDomain(TeslaProto.DOMAIN_VCSEC));
    }

    private function sessionInfo(msg as Dictionary<Number, Number or ByteArray>) as ByteArray {
        var req = Pb.parse(Pb.getBytes(msg, 14) as ByteArray);
        var pub = Pb.getBytes(req, 1);
        var challenge = Pb.getBytes(req, 2);
        var uuid = Pb.getBytes(msg, 51);
        var info;
        var tag = new [32]b;
        if (pub == null || challenge == null || !trusts(pub as ByteArray)) {
            info = new PbWriter().uint32(5, 1).buf; // KEY_NOT_ON_WHITELIST
        } else {
            info = new PbWriter()
                .uint32NonZero(1, _counter)
                .bytes(2, TeslaKey.publicRaw(_kp))
                .bytes(3, _epoch)
                .fixed32(4, clock())
                .buf;
            var k = TeslaKey.sessionKey(_kp, pub as ByteArray) as ByteArray;
            var meta = new TeslaProto.Meta()
                .add(TeslaProto.TAG_SIGNATURE_TYPE, [TeslaProto.SIG_HMAC]b)
                .add(TeslaProto.TAG_PERSONALIZATION, _vin)
                .add(TeslaProto.TAG_CHALLENGE, challenge as ByteArray)
                .finish();
            meta.addAll(info);
            tag = TeslaProto.hmac(TeslaProto.hmac(k, Bytes.ascii("session info")), meta);
        }
        var w = reply(msg)
            .bytes(15, info)
            .message(13, new PbWriter().message(6, new PbWriter().bytes(1, tag)));
        if (uuid != null) {
            w.bytes(50, uuid as ByteArray);
        }
        return w.buf;
    }

    // Raw add-key request. A real car waits for the key card tap; we pretend it happened.
    private function addKey(msg as Dictionary<Number, Number or ByteArray>) as Void {
        var signed = Pb.parse(Pb.getBytes(msg, 1) as ByteArray);
        var unsigned = Pb.parse(Pb.getBytes(signed, 2) != null ? Pb.getBytes(signed, 2) as ByteArray : []b);
        var op = Pb.parse(Pb.getBytes(unsigned, 16) != null ? Pb.getBytes(unsigned, 16) as ByteArray : []b);
        var perm = Pb.parse(Pb.getBytes(op, 5) != null ? Pb.getBytes(op, 5) as ByteArray : []b);
        var key = Pb.parse(Pb.getBytes(perm, 1) != null ? Pb.getBytes(perm, 1) as ByteArray : []b);
        var pub = Pb.getBytes(key, 1);
        if (pub != null && !trusts(pub as ByteArray)) {
            keys.add(pub as ByteArray);
            if (_persist) {
                Storage.setValue("pretendKeys", keys as Array<Storage.ValueType>);
            }
        }
    }

    private function status(msg as Dictionary<Number, Number or ByteArray>) as ByteArray {
        var vs = new PbWriter().uint32NonZero(2, locked ? 1 : 0).uint32(3, 2); // lock state, asleep
        var from = new PbWriter().message(1, vs);
        return reply(msg).bytes(10, from.buf).buf;
    }

    private function fault(msg as Dictionary<Number, Number or ByteArray>, code as Number) as ByteArray {
        var w = reply(msg).message(12, new PbWriter().uint32(1, 2).uint32(2, code));
        var uuid = Pb.getBytes(msg, 51);
        if (uuid != null) {
            w.bytes(50, uuid as ByteArray);
        }
        return w.buf;
    }

    private function command(msg as Dictionary<Number, Number or ByteArray>, payload as ByteArray) as ByteArray {
        var sig = Pb.parse(Pb.getBytes(msg, 13) as ByteArray);
        var signer = Pb.parse(Pb.getBytes(sig, 1) != null ? Pb.getBytes(sig, 1) as ByteArray : []b);
        var pub = Pb.getBytes(signer, 1);
        var gcm = Pb.parse(Pb.getBytes(sig, 5) != null ? Pb.getBytes(sig, 5) as ByteArray : []b);
        if (pub == null || gcm == null || !trusts(pub as ByteArray)) {
            return fault(msg, 3); // UNKNOWN_KEY_ID
        }
        var nonce = Pb.getBytes(gcm, 2);
        var tag = Pb.getBytes(gcm, 5);
        var counter = Pb.getNumber(gcm, 3);
        var expires = Pb.getNumber(gcm, 4);
        var flags = Pb.getNumber(msg, 52);
        var id = Bytes.toHex(pub as ByteArray);
        var last = _lastCounter[id];
        if (nonce == null || tag == null || (last != null && counter <= (last as Number))) {
            return fault(msg, 6); // INVALID_TOKEN_OR_COUNTER (replay)
        }
        if (expires < clock()) {
            return fault(msg, 17); // TIME_EXPIRED
        }
        var k = TeslaKey.sessionKey(_kp, pub as ByteArray) as ByteArray;
        var meta = new TeslaProto.Meta()
            .add(TeslaProto.TAG_SIGNATURE_TYPE, [TeslaProto.SIG_AES_GCM_PERSONALIZED]b)
            .add(TeslaProto.TAG_DOMAIN, [TeslaProto.DOMAIN_VCSEC]b)
            .add(TeslaProto.TAG_PERSONALIZATION, _vin)
            .add(TeslaProto.TAG_EPOCH, _epoch)
            .addU32(TeslaProto.TAG_EXPIRES_AT, expires)
            .addU32(TeslaProto.TAG_COUNTER, counter)
            .addU32(TeslaProto.TAG_FLAGS, flags)
            .finish();
        var plain = new AesGcm(k).open(nonce as ByteArray, payload, TeslaProto.sha256(meta), tag as ByteArray);
        if (plain == null) {
            return fault(msg, 5); // INVALID_SIGNATURE
        }
        _lastCounter[id] = counter;
        var unsignedMsg = Pb.parse(plain as ByteArray);
        if (unsignedMsg != null && unsignedMsg.hasKey(2)) {
            locked = Pb.getNumber(unsignedMsg, 2) == TeslaProto.RKE_LOCK;
            if (_persist) {
                Storage.setValue("pretendLocked", locked);
            }
        }
        // Encrypted final reply (an empty FromVCSECMessage: done), bound to this request.
        _counter += 1;
        var respPlain = []b;
        var reqHash = [TeslaProto.SIG_AES_GCM_PERSONALIZED]b;
        reqHash.addAll(tag as ByteArray);
        var rmeta = new TeslaProto.Meta()
            .add(TeslaProto.TAG_SIGNATURE_TYPE, [TeslaProto.SIG_AES_GCM_RESPONSE]b)
            .add(TeslaProto.TAG_DOMAIN, [TeslaProto.DOMAIN_VCSEC]b)
            .add(TeslaProto.TAG_PERSONALIZATION, _vin)
            .addU32(TeslaProto.TAG_COUNTER, _counter)
            .addU32(TeslaProto.TAG_FLAGS, flags)
            .add(TeslaProto.TAG_REQUEST_HASH, reqHash)
            .addU32(TeslaProto.TAG_FAULT, 0)
            .finish();
        var rnonce = Bytes.random(12);
        var sealed = new AesGcm(k).seal(rnonce, respPlain, TeslaProto.sha256(rmeta));
        var w = reply(msg)
            .bytes(10, sealed[0])
            .message(13, new PbWriter().message(9, new PbWriter().bytes(1, rnonce).uint32(2, _counter).bytes(3, sealed[1])))
            .uint32NonZero(52, flags);
        var uuid = Pb.getBytes(msg, 51);
        if (uuid != null) {
            w.bytes(50, uuid as ByteArray);
        }
        return w.buf;
    }
}
