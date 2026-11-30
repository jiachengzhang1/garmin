import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.Timer;

typedef BleStep as Method(step as Symbol) as Void;
typedef BleDone as Method(ok as Boolean, code as String) as Void;

// Phone-free lock/unlock: talks to the car directly over Bluetooth.
// Actions:
//   :lock / :unlock  handshake, then one encrypted command, then check the reply
//   :addKey          ask the car to add this watch's key (you then tap the key card)
//   :check           handshake only: is this watch's key on the car?
module BleKeyStore {
    // True once the car has confirmed it knows this watch's key.
    function ready() as Boolean {
        var v = Storage.getValue("bleReady");
        return (v instanceof Boolean) && v && TeslaKey.exists();
    }

    function setReady(on as Boolean) as Void {
        Storage.setValue("bleReady", on);
    }

    function saveVin(v as String) as Void {
        if (v.length() == 17 && !v.equals(vin())) {
            Storage.setValue("vin", v);
            setReady(false); // a different car: its key list must be checked again
        }
    }

    function vin() as String or Null {
        var v = Storage.getValue("vin");
        return (v instanceof String && v.length() == 17) ? v : null;
    }

    function forget() as Void {
        TeslaKey.forget();
        Storage.deleteValue("bleReady");
    }
}

class BleKey {

    const TIMEOUT_MS = 25000;
    const COMMAND_TTL_S = 15;

    private var _action as Symbol;
    private var _vin as String;
    private var _onStep as BleStep;
    private var _onDone as BleDone;
    private var _link as TeslaBle;
    private var _kp as Cryptography.KeyPair;
    private var _pub as ByteArray;
    private var _session as TeslaSession;
    private var _uuid as ByteArray = []b;
    private var _routing as ByteArray = []b;
    private var _phase as Symbol = :connecting;
    private var _timer as Timer.Timer or Null = null;
    private var _finished as Boolean = false;

    function initialize(action as Symbol, vin as String, onStep as BleStep, onDone as BleDone) {
        _action = action;
        _vin = vin;
        _onStep = onStep;
        _onDone = onDone;
        _kp = TeslaKey.loadOrCreate();
        _pub = TeslaKey.publicRaw(_kp);
        _session = new TeslaSession(vin);
        _link = new TeslaBle(method(:onReady), method(:onMessage), method(:onLinkError));
    }

    function start() as Void {
        _onStep.invoke(:finding);
        _timer = new Timer.Timer();
        (_timer as Timer.Timer).start(method(:onTimeout), TIMEOUT_MS, false);
        _link.start(TeslaProto.localName(_vin));
    }

    function cancel() as Void {
        finish(false, "cancelled");
    }

    function onReady() as Void {
        if (_action == :addKey) {
            _phase = :command;
            _link.sendThen(TeslaProto.addKeyRequest(_pub), method(:onAddKeySent));
            return;
        }
        _onStep.invoke(:talking);
        _routing = Bytes.random(16);
        _uuid = Bytes.random(16);
        _phase = :handshake;
        _link.send(TeslaProto.sessionRequest(_pub, _routing, _uuid));
    }

    // The car now waits for a key-card tap; we can't see that from here.
    // Whether it worked is checked afterwards with a :check.
    function onAddKeySent() as Void {
        finish(true, "sent");
    }

    // A reply to us carries our request id, or at least our routing address.
    // Anything else (e.g. a status broadcast) is ignored.
    private function isForUs(msg as Dictionary<Number, Number or ByteArray>) as Boolean {
        var replyTo = Pb.getBytes(msg, 50);
        if (replyTo != null) {
            return Bytes.equal(replyTo, _uuid);
        }
        var to = Pb.getBytes(msg, 6);
        if (to == null) {
            return false;
        }
        var addr = Pb.getBytes(Pb.parse(to), 2);
        return addr != null && Bytes.equal(addr, _routing);
    }

    function onMessage(message as ByteArray) as Void {
        if (_phase == :connecting || _action == :addKey) {
            return;
        }
        var msg = Pb.parse(message);
        if (msg == null || !isForUs(msg)) {
            return;
        }
        if (_phase == :handshake) {
            var err = _session.acceptSessionInfo(message, _kp, _uuid);
            if (err != null) {
                if (_session.notPaired || "fault3".equals(err) || "fault4".equals(err)) {
                    BleKeyStore.setReady(false); // unknown / inactive key
                    err = "not_paired";
                }
                finish(false, err as String);
                return;
            }
            if (_action == :check) {
                BleKeyStore.setReady(true);
                finish(true, "paired");
                return;
            }
            var rke = _action == :unlock ? TeslaProto.RKE_UNLOCK : TeslaProto.RKE_LOCK;
            _uuid = Bytes.random(16);
            _phase = :command;
            _link.send(_session.command(TeslaProto.rkePlain(rke), _pub, _routing, _uuid,
                Bytes.random(12), _session.carNow() + COMMAND_TTL_S));
        } else if (_phase == :command) {
            var err = _session.checkReply(message);
            if ("fault3".equals(err) || "fault4".equals(err)) {
                BleKeyStore.setReady(false);
                err = "not_paired";
            }
            finish(err == null, err == null ? "ok" : err as String);
        }
    }

    function onLinkError(code as String) as Void {
        finish(false, code);
    }

    function onTimeout() as Void {
        _timer = null;
        finish(false, _phase == :connecting ? "not_found" : "timeout");
    }

    private function finish(ok as Boolean, code as String) as Void {
        if (_finished) {
            return;
        }
        _finished = true;
        if (_timer != null) {
            (_timer as Timer.Timer).stop();
            _timer = null;
        }
        _link.close();
        _onDone.invoke(ok, code);
    }
}
