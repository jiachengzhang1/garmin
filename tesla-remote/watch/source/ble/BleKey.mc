import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.Time;
import Toybox.Timer;

typedef BleStep as Method(step as Symbol) as Void;
typedef BleDone as Method(ok as Boolean, code as String) as Void;

// Phone-free lock/unlock: talks to the car directly over Bluetooth.
// Actions (one at a time, on one connection):
//   :status          read the lock state (unsigned, read-only; works while the car sleeps)
//   :lock / :unlock  handshake, then one encrypted command, then check the reply
//   :addKey          ask the car to add this watch's key (you then tap the key card)
//   :check           handshake only: is this watch's key on the car?
module BleKeyStore {
    // True once the car has confirmed it knows this watch's key.
    function ready() as Boolean {
        var v = Storage.getValue("bleReady");
        // Also needs the car's key pinned by the setup check: without it the
        // watch couldn't tell your car from a look-alike.
        return (v instanceof Boolean) && v && TeslaKey.exists() && carPin() != null;
    }

    function setReady(on as Boolean) as Void {
        Storage.setValue("bleReady", on);
    }

    // The home screen's automatic lock-state read must not nag or drain:
    // none for a minute after one failed (car away: each app open would scan
    // 35 s), and none at all after you said no to the watch's Bluetooth
    // prompt, until a Bluetooth lock/unlock/check you started works.
    function autoReadAllowed() as Boolean {
        var off = Storage.getValue("bleNoAuto");
        if (off instanceof Boolean && off) {
            return false;
        }
        var at = Storage.getValue("bleFailAt");
        return !(at instanceof Number) || Time.now().value() - at >= 60 || Time.now().value() < at;
    }

    function autoReadFailed(declined as Boolean) as Void {
        Storage.setValue("bleFailAt", Time.now().value());
        if (declined) {
            Storage.setValue("bleNoAuto", true);
        }
    }

    function autoReadOk() as Void {
        Storage.deleteValue("bleFailAt");
        Storage.deleteValue("bleNoAuto");
    }

    // A VIN as typed in the settings → the clean VIN, or null if it can't be
    // one: 17 characters, letters and digits but never I, O or Q. (Tested.)
    function normalizeVin(s as String) as String or Null {
        var out = "";
        var cs = s.toUpper().toCharArray();
        for (var i = 0; i < cs.size(); i++) {
            var c = cs[i];
            if (c == ' ' || c == '-') {
                continue; // spaces and dashes typed for readability
            }
            var ok = (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z');
            if (!ok || c == 'I' || c == 'O' || c == 'Q') {
                return null;
            }
            out += c.toString();
        }
        return out.length() == 17 ? out : null;
    }

    function saveVin(v as String) as Void {
        if (v.length() == 17 && !v.equals(vin())) {
            var had = vin() != null;
            Storage.setValue("vin", v);
            setReady(false); // a different car: its key list must be checked again
            if (had) {
                clearCarPin();       // ... and its key learned again, in that car
                Cache.forgetLock();  // the old car's lock state means nothing now
            }
        }
    }

    // No car any more (key edition: the VIN was cleared or is wrong in the
    // settings). The watch's own key stays; it's just not any car's key now.
    function forgetCar() as Void {
        if (gBle != null) {
            (gBle as BleKey).cancel();
            gBle = null;
        }
        Storage.deleteValue("vin");
        Storage.deleteValue("bleReady");
        clearCarPin();
        Cache.forgetLock();
    }

    function vin() as String or Null {
        var v = Storage.getValue("vin");
        return (v instanceof String && v.length() == 17) ? v : null;
    }

    function forget() as Void {
        if (gBle != null) {
            (gBle as BleKey).cancel(); // it still holds the old key in memory
            gBle = null;
        }
        TeslaKey.forget();
        Storage.deleteValue("bleReady");
        clearCarPin();
    }

    // Your car's public key, saved by the setup check (done in the car).
    function carPin() as ByteArray or Null {
        var v = Storage.getValue("carPub");
        return (v instanceof ByteArray) ? v : null;
    }

    function setCarPin(pub as ByteArray) as Void {
        Storage.setValue("carPub", pub);
    }

    // Setup starts over (you're in the car with the key card): learn the key again.
    function clearCarPin() as Void {
        Storage.deleteValue("carPub");
    }
}

// One Bluetooth connection to the car, shared by the whole app.
// After an action it can stay connected for a short while ("warm"), so a
// press right after opening the app acts at once. It never acts by itself:
// every lock/unlock starts from a button press.
class BleKey {

    const CONNECT_MS = 35000;   // finding + connecting (incl. the watch's "Continue" prompt)
    const REPLY_MS = 12000;     // first part of each answer from the car (chunks can be ~1 s apart)
    const COMMAND_TTL_S = 15;   // a sent command is void after this
    const BUSY_RETRY_MS = 1000; // car busy (waking up): send a fresh command after this
    const MAX_BUSY = 4;         // ... at most this many times, within COMMAND_TTL_S
    const ACCEPT_MS = 3000;     // after a signed "accepted", wait this long for the final reply
    const EXTEND_MS = 2000;     // the line is still busy (sending, or the car talking): wait this much longer...
    const MAX_EXTENDS = 14;     // ... at most this many times: 12 + 28 = 40 s per answer, then give up

    private var _vin as String;
    private var _link as CarLink;
    private var _kp as Cryptography.KeyPair or Null = null;
    private var _pub as ByteArray = []b;
    private var _session as TeslaSession;
    private var _uuid as ByteArray = []b;
    private var _routing as ByteArray = []b;

    private var _connected as Boolean = false;
    private var _connecting as Boolean = false;
    private var _keepMs as Number = 0;
    private var _idleTimer as Later or Null = null;

    // The action in progress (null = none).
    private var _action as Symbol or Null = null;
    private var _phase as Symbol = :none;
    private var _onStep as BleStep or Null = null;
    private var _onDone as BleDone or Null = null;
    private var _timer as Later or Null = null;
    // One action may wait behind a :status read (e.g. you press Unlock while it reads).
    private var _next as Array or Null = null;
    private var _tries as Number = 0;        // busy retries in this action
    private var _retry as Later or Null = null;
    private var _accepted as Boolean = false; // the car signed "accepted" for this command
    private var _sentStep as Boolean = false; // :sent reported (log once, even with retries)
    private var _cmdStart as Number = 0;
    private var _extends as Number = 0;      // timer extensions while a reply was arriving

    function initialize(vin as String) {
        _vin = vin;
        _session = new TeslaSession(vin);
        _link = newCarLink(method(:onReady), method(:onMessage), method(:onLinkError));
    }

    function vin() as String {
        return _vin;
    }

    function isBusy() as Boolean {
        return _action != null;
    }

    function isConnected() as Boolean {
        return _connected;
    }

    // Run one action. keepMs > 0: stay connected that long afterwards.
    function run(action as Symbol, onStep as BleStep, onDone as BleDone, keepMs as Number) as Void {
        if (_action != null) {
            if (_action == :status && _next == null) {
                _next = [action, onStep, onDone, keepMs];
                return;
            }
            onDone.invoke(false, "busy");
            return;
        }
        stopIdle();
        BleDebug.mark(BleDebug.sym(action) + (_connected ? " (connected)" : ""));
        _action = action;
        _onStep = onStep;
        _onDone = onDone;
        _keepMs = keepMs;
        _tries = 0;
        _accepted = false;
        _sentStep = false;
        // The key is made on first setup; a :status read uses it too (for the
        // handshake that proves which car answered) but never creates it.
        if (_kp == null && (action != :status || TeslaKey.exists())) {
            _kp = TeslaKey.loadOrCreate();
            _pub = TeslaKey.publicRaw(_kp as Cryptography.KeyPair);
        }
        if (_connected) {
            perform();
        } else if (!_connecting) {
            _connecting = true;
            _phase = :connecting;
            onStep.invoke(:finding);
            startTimer(CONNECT_MS);
            // Car not learned yet (setup): only a car right next to you, never a neighbour's.
            _link.start(TeslaProto.localName(_vin), BleKeyStore.carPin() == null);
        }
    }

    // BACK pressed: stop, and hang up (a command already sent may still happen).
    function cancel() as Void {
        _next = null;
        if (_action != null) {
            finish(false, "cancelled");
        }
        close();
    }

    function close() as Void {
        stopTimer();
        stopRetry();
        stopIdle();
        _connected = false;
        _connecting = false;
        _link.close();
    }

    function onReady() as Void {
        _connecting = false;
        _connected = true;
        if (_action != null) {
            perform();
        } else {
            close(); // a late connect after a cancel/timeout: nobody is waiting for it
        }
    }

    private function perform() as Void {
        stopRetry();
        var action = _action as Symbol;
        _routing = Bytes.random(16);
        _uuid = Bytes.random(16);
        startTimer(REPLY_MS);
        BleDebug.add("ready: sending " + BleDebug.sym(action));
        if (action == :addKey) {
            _phase = :addKey;
            _link.sendThen(TeslaProto.addKeyRequest(_pub), method(:onAddKeySent));
            return;
        }
        (_onStep as BleStep).invoke(:talking);
        if (action == :status && BleKeyStore.carPin() == null) {
            _phase = :status;
            _link.send(TeslaProto.statusRequest(_routing, _uuid));
        } else {
            // Also for :status once the car is known: the signed handshake proves
            // it's YOUR car (not a neighbour's Tesla found by beacon) before the
            // screen shows its lock state.
            _phase = :handshake;
            _session.pinnedCar = BleKeyStore.carPin();
            _link.send(TeslaProto.sessionRequest(_pub, _routing, _uuid));
        }
    }

    // The car now waits for a key-card tap; we can't see that from here.
    // Whether it worked is checked afterwards with a :check.
    function onAddKeySent() as Void {
        finish(true, "sent");
    }

    // A reply to us carries our request id, or at least our routing address.
    // Anything else (e.g. a broadcast) is ignored.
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
        if (_action == null || _phase == :connecting || _phase == :addKey) {
            return;
        }
        var msg = Pb.parse(message);
        if (msg == null || !isForUs(msg)) {
            BleDebug.add("rx not for us: " + BleDebug.reply(message));
            return;
        }
        BleDebug.add("rx " + BleDebug.sym(_phase) + ": " + BleDebug.reply(message));
        if (_phase == :status) {
            var lk = TeslaProto.lockState(message);
            if (lk != null) {
                finish(true, (lk as Boolean) ? "locked" : "unlocked");
            }
            return; // not the status yet: keep waiting
        }
        if (_phase == :handshake) {
            var err = _session.acceptSessionInfo(message, _kp as Cryptography.KeyPair, _uuid);
            if (err == null) {
                // The car read its clock when it STARTED sending; on the watch
                // the last chunk comes ~9 s later. Count from the first chunk,
                // or every command would expire ~9 s early. Capped (10 s): the
                // framing isn't signed, so a relay could fake an early start.
                var started = _link.messageStartedAt();
                var shift = started != 0 ? TeslaProto.clockShift(_session.clockAtMs - started) : 0;
                if (shift > 0) {
                    _session.clockAtMs -= shift;
                    BleDebug.add("car clock from first chunk (" + (shift / 100 / 10.0).format("%.1f") + "s earlier)");
                }
            }
            BleDebug.add("handshake: " + (err == null ? "ok" : err as String) + (_session.notPaired ? " (signed not-paired)" : ""));
            if ("fault1".equals(err)) {
                // Busy: a waking car says "try again". Still our car, just not ready.
                if (retryLater()) {
                    return;
                }
                finish(false, "busy");
                return;
            }
            // Your pinned car signed "this key isn't on my list": it IS your car,
            // so don't go looking for another one; report it.
            var ourCarSaidSo = _session.notPaired && _session.pinnedCar != null;
            if (err != null && !ourCarSaidSo && _link.tryAnother()) {
                // Found by beacon only, and this car isn't ours (or won't talk
                // to us): the link moves on to the next car it saw.
                stopTimer();
                _connected = false;
                _connecting = true;
                _phase = :connecting;
                startTimer(CONNECT_MS);
                return;
            }
            if (err != null) {
                if (_session.notPaired) {
                    BleKeyStore.setReady(false); // the car signed it: key not on its list
                    err = "not_paired";
                } else if ("not_paired_unverified".equals(err)) {
                    err = "not_paired"; // tell you, but an unsigned claim changes nothing
                }
                finish(false, err as String);
                return;
            }
            if (_action == :status) {
                _phase = :status; // your car, verified: now read its lock state
                _uuid = Bytes.random(16);
                startTimer(REPLY_MS);
                _link.send(TeslaProto.statusRequest(_routing, _uuid));
                return;
            }
            if (_action == :check) {
                // Only the setup/check step (you, in the car) may learn the car's key.
                if (BleKeyStore.carPin() == null) {
                    BleKeyStore.setCarPin(_session.carPublic);
                }
                BleKeyStore.setReady(true);
                finish(true, "paired");
                return;
            }
            if (BleKeyStore.carPin() == null) {
                finish(false, "no_pin"); // never lock/unlock an unverified car
                return;
            }
            _cmdStart = System.getTimer();
            sendCommand();
        } else if (_phase == :command) {
            var err = _session.checkReply(message);
            BleDebug.add("reply check: " + (err == null ? "done (signed)" : err as String));
            if ("unconfirmed".equals(err)) {
                return; // unsigned: proves nothing, wait for the car's signed reply (or time out)
            }
            if ("accepted".equals(err)) {
                // Signed "accepted": the car took it. Tesla's library waits for the
                // final reply (no commandStatus); give it a moment.
                _accepted = true;
                startTimer(ACCEPT_MS);
                return;
            }
            if ("busy".equals(err)) {
                if (retryLater()) {
                    return;
                }
            }
            if ("fault3".equals(err) || "fault4".equals(err)) {
                err = "not_paired";
            }
            finish(err == null, err == null ? "ok" : err as String);
        }
    }

    // One signed lock/unlock (fresh counter, uuid and 15 s expiry each time).
    private function sendCommand() as Void {
        var rke = _action == :unlock ? TeslaProto.RKE_UNLOCK : TeslaProto.RKE_LOCK;
        _uuid = Bytes.random(16);
        _phase = :command;
        _accepted = false;
        startTimer(REPLY_MS);
        if (_onStep != null && !_sentStep) {
            _sentStep = true;
            (_onStep as BleStep).invoke(:sent); // from here on it may happen: log it
        }
        _link.send(_session.command(TeslaProto.rkePlain(rke), _pub, _routing, _uuid,
            Bytes.random(12), _session.carNow() + COMMAND_TTL_S));
    }

    // The car said "busy": try the same step again shortly (lock/unlock are
    // safe to repeat). False when out of tries or time.
    private function retryLater() as Boolean {
        if (_tries >= MAX_BUSY || (_phase == :command && System.getTimer() - _cmdStart > COMMAND_TTL_S * 1000)) {
            return false;
        }
        _tries++;
        BleDebug.add("car busy: retry " + _tries.toString() + " in " + BUSY_RETRY_MS.toString() + " ms");
        stopTimer();
        stopRetry();
        _retry = new Later();
        (_retry as Later).start(method(:onRetry), BUSY_RETRY_MS, false);
        return true;
    }

    function onRetry() as Void {
        _retry = null;
        if (_action == null || !_connected) {
            return;
        }
        if (_phase == :command) {
            sendCommand();
        } else {
            perform(); // handshake again (fresh routing address and request id)
        }
    }

    private function stopRetry() as Void {
        if (_retry != null) {
            (_retry as Later).stop();
            _retry = null;
        }
    }

    function onLinkError(code as String) as Void {
        _connected = false;
        _connecting = false;
        stopIdle();
        if (_action != null) {
            finish(false, code);
        }
    }

    function onTimeout() as Void {
        _timer = null;
        var connecting = _phase == :connecting;
        if (!connecting && _extends < MAX_EXTENDS && _link.active()) {
            // Still sending, or a reply to us is still arriving (Bluetooth
            // chunks ~1 s apart on the watch): wait instead of giving up
            // mid-reply. The car's chatter doesn't count. 40 s in all at most.
            _extends++;
            BleDebug.add("line busy, waiting (" + _extends.toString() + ")");
            _timer = new Later();
            (_timer as Later).start(method(:onTimeout), EXTEND_MS, false);
            return;
        }
        BleDebug.add("timeout in phase " + BleDebug.sym(_phase) + (_accepted ? " (after signed accept)" : ""));
        if (_phase == :command && _accepted) {
            // The car signed "accepted" for this exact command; the final reply
            // didn't come. That signature is the car's own word: count it.
            finish(true, "ok");
            return;
        }
        if (_phase == :handshake && _link.tryAnother()) {
            // This car never answered: maybe not ours. Try the next one seen.
            _connected = false;
            _connecting = true;
            _phase = :connecting;
            startTimer(CONNECT_MS);
            return;
        }
        // Found a car but it never got ready (e.g. the watch's "Continue" prompt
        // left open): say so, rather than "not found".
        var code = connecting ? (_link.found() ? "no_answer" : "not_found") : "timeout";
        if (connecting) {
            close(); // stop scanning
        }
        finish(false, code);
    }

    private function finish(ok as Boolean, code as String) as Void {
        if (_action == null) {
            return;
        }
        stopTimer();
        stopRetry();
        BleDebug.add("done: " + (ok ? "OK " : "FAIL ") + code);
        var done = _onDone as BleDone;
        var finished = _action as Symbol;
        _action = null;
        _phase = :none;
        _onStep = null;
        _onDone = null;
        var next = _next;
        _next = null;
        // Keep the connection only if it worked and someone asked to.
        if (!ok || _keepMs <= 0) {
            close();
        } else if (_connected) {
            _idleTimer = new Later();
            (_idleTimer as Later).start(method(:onIdle), _keepMs, false);
        }
        done.invoke(ok, code);
        if (next != null) {
            var n = next as Array;
            if (finished == :status && !ok) {
                // The press waited behind a failed state read: don't fire it
                // late (after reconnecting); report and let you press again.
                (n[2] as BleDone).invoke(false, code);
            } else {
                run(n[0] as Symbol, n[1] as BleStep, n[2] as BleDone, n[3] as Number);
            }
        }
    }

    function onIdle() as Void {
        _idleTimer = null;
        if (_action == null) {
            close();
        }
    }

    private function startTimer(ms as Number) as Void {
        stopTimer();
        _extends = 0;
        _timer = new Later();
        (_timer as Later).start(method(:onTimeout), ms, false);
    }

    private function stopTimer() as Void {
        if (_timer != null) {
            (_timer as Later).stop();
            _timer = null;
        }
    }

    private function stopIdle() as Void {
        if (_idleTimer != null) {
            (_idleTimer as Later).stop();
            _idleTimer = null;
        }
    }
}

var gBle as BleKey or Null = null;

// The shared connection for the saved car (null until the VIN is known).
function bleKey() as BleKey or Null {
    var vin = BleKeyStore.vin();
    if (vin == null) {
        BleDebug.mark("no VIN saved");
        return null;
    }
    if (gBle == null || !(gBle as BleKey).vin().equals(vin)) {
        if (gBle != null) {
            (gBle as BleKey).cancel(); // ends any running action with a result
        }
        gBle = new BleKey(vin as String);
    }
    return gBle;
}
