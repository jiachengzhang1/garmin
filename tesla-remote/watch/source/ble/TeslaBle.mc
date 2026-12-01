import Toybox.BluetoothLowEnergy;
import Toybox.Lang;

typedef LinkMessage as Method(message as ByteArray) as Void;
typedef LinkError as Method(code as String) as Void;
typedef LinkReady as Method() as Void;

// Bluetooth link to the car (Tesla's BLE transport): find the car, connect,
// subscribe to replies, send length-prefixed messages in small chunks, and
// reassemble replies.
//
// Finding the car: its advertised name if the watch sees it (connect at
// once). Watches often don't (see TeslaAdv), so otherwise collect Tesla
// beacons for a moment and try the strongest; if the handshake shows it's
// another car, BleKey calls tryAnother() for the next one.
class TeslaBle extends BluetoothLowEnergy.BleDelegate {

    const CHUNK = 20;          // bytes per write (default BLE MTU 23 minus 3)
    const GATHER_MS = 1500;    // after the first beacon, listen this long for others
    const MAX_CARS = 4;        // beacons remembered per scan
    const NEAR_RSSI = -60;
    const RX_GAP_MS = 3000;    // the car counts as still talking if a chunk came this recently     // setup: inside the car it measured -44..-49; a car next door -85..-94

    private static var _profileReady as Boolean = false;
    private static var _registering as Boolean = false;

    private var _service as BluetoothLowEnergy.Uuid;
    private var _toCar as BluetoothLowEnergy.Uuid;
    private var _fromCar as BluetoothLowEnergy.Uuid;
    private var _name as String = "";
    private var _device as BluetoothLowEnergy.Device or Null = null;
    private var _tx as BluetoothLowEnergy.Characteristic or Null = null;
    private var _queue as Array<ByteArray> = [];
    private var _framer as Framer = new Framer();
    private var _closing as Boolean = false;
    private var _onReady as LinkReady;
    private var _onMessage as LinkMessage;
    private var _onError as LinkError;
    private var _onSent as LinkReady or Null = null;

    // Scan: Tesla beacons seen (strongest first), and which one we're on.
    private var _cars as Array<BluetoothLowEnergy.ScanResult> = [];
    private var _rssi as Array<Number> = [];
    private var _tried as Number = 0;
    private var _byName as Boolean = false;
    private var _gather as Later or Null = null;
    private var _drops as Number = 0;   // disconnects to ignore: cars we just left, leftovers we dropped

    // Debug counters for the scan (see BleDebug).
    private var _adverts as Number = 0;
    private var _named as Number = 0;
    private var _teslaNamed as Number = 0;
    private var _summaryAt as Number = 0;
    private var _rxChunks as Number = 0;
    private var _lastRx as Number = 0;
    private var _curStart as Number = 0;   // first chunk of the message in the buffer
    private var _doneStart as Number = 0;  // first chunk of the message being delivered
    private var _txStart as Number = 0;
    private var _nearOnly as Boolean = false;
    private var _weak as Number = 0;

    function initialize(onReady as LinkReady, onMessage as LinkMessage, onError as LinkError) {
        BleDelegate.initialize();
        _service = BluetoothLowEnergy.stringToUuid("00000211-b2d1-43f0-9b88-960cebf8b91e");
        _toCar = BluetoothLowEnergy.stringToUuid("00000212-b2d1-43f0-9b88-960cebf8b91e");
        _fromCar = BluetoothLowEnergy.stringToUuid("00000213-b2d1-43f0-9b88-960cebf8b91e");
        _onReady = onReady;
        _onMessage = onMessage;
        _onError = onError;
    }

    function start(localName as String, nearOnly as Boolean) as Void {
        _name = localName;
        _nearOnly = nearOnly;
        _weak = 0;
        _closing = false;
        _cars = [];
        _rssi = [];
        _tried = 0;
        _byName = false;
        _drops = 0;
        _adverts = 0;
        _named = 0;
        _teslaNamed = 0;
        _summaryAt = System.getTimer();
        BleDebug.add("scan for " + localName.substring(0, 5) + "…" + (nearOnly ? " near only," : "") + " profile " + (_profileReady ? "ready" : "registering")
            + ", free conns " + BluetoothLowEnergy.getAvailableConnectionCount().toString());
        _drops = dropLeftovers();
        BluetoothLowEnergy.setDelegate(self);
        if (_profileReady) {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            return;
        }
        if (_registering) {
            return; // the pending registration's callback starts the scan
        }
        _registering = true;
        try {
            BluetoothLowEnergy.registerProfile({
                :uuid => _service,
                :characteristics => [
                    { :uuid => _toCar, :descriptors => [] },
                    { :uuid => _fromCar, :descriptors => [BluetoothLowEnergy.cccdUuid()] }
                ]
            });
        } catch (e) {
            _registering = false;
            BleDebug.add("registerProfile threw: " + e.getErrorMessage());
            fail("profile");
        }
    }

    // A car was found and is being connected.
    function found() as Boolean {
        return _device != null;
    }

    function active() as Boolean {
        return !_closing && (_queue.size() > 0 || System.getTimer() - _lastRx < RX_GAP_MS);
    }

    function messageStartedAt() as Number {
        return _doneStart;
    }

    // A device still paired from an earlier attempt (e.g. one cancelled while
    // the watch's "Continue" prompt was up) holds a connection slot and is no
    // longer reported by scans: seen at the car (free conns 5 -> 4, and the
    // -44 dBm car vanished from later scans). Unpair everything this app holds.
    static function dropLeftovers() as Number {
        var it = BluetoothLowEnergy.getPairedDevices();
        var n = 0;
        for (var d = it.next(); d != null; d = it.next()) {
            BluetoothLowEnergy.unpairDevice(d as BluetoothLowEnergy.Device);
            n++;
        }
        if (n > 0) {
            BleDebug.add("dropped " + n.toString() + " leftover paired device(s)");
        }
        return n;
    }

    function onProfileRegister(uuid as BluetoothLowEnergy.Uuid, status as BluetoothLowEnergy.Status) as Void {
        BleDebug.add("profile status " + status.toString());
        _registering = false;
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            _profileReady = true;
            if (!_closing) { // (BACK during registration: don't start scanning)
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            }
        } else {
            fail("profile");
        }
    }

    function onScanStateChange(state as BluetoothLowEnergy.ScanState, status as BluetoothLowEnergy.Status) as Void {
        BleDebug.add("scan state " + state.toString() + " status " + status.toString());
    }

    function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        if (_device != null || _closing) {
            return;
        }
        for (var r = scanResults.next(); r != null; r = scanResults.next()) {
            var result = r as BluetoothLowEnergy.ScanResult;
            var name = result.getDeviceName();
            var raw = result.getRawData();
            var kind = TeslaAdv.classify(name, raw, _name);
            _adverts++;
            if (name == null) {
                name = TeslaAdv.nameIn(raw);
            }
            if (name != null) {
                _named++;
                var n = name as String;
                if (kind == TeslaAdv.NONE && n.length() == 18 && "S".equals(n.substring(0, 1))) {
                    _teslaNamed++;
                    if (_teslaNamed <= 3) {
                        BleDebug.add("other Tesla name " + n.substring(0, 5) + "… rssi " + result.getRssi().toString());
                    }
                }
            }
            if (kind == TeslaAdv.OURS) {
                BleDebug.add("OUR NAME seen, rssi " + result.getRssi().toString() + (result.getDeviceName() == null ? " (from raw)" : ""));
                _byName = true;
                stopGather();
                connectTo(result);
                return;
            } else if (kind == TeslaAdv.BEACON) {
                remember(result, result.getRssi());
            }
        }
        if (System.getTimer() - _summaryAt >= 3000) {
            _summaryAt = System.getTimer();
            BleDebug.add("scan: " + _adverts.toString() + " adverts, " + _named.toString() + " named, "
                + _cars.size().toString() + " Tesla beacons");
        }
        if (_cars.size() > 0 && _gather == null) {
            _gather = new Later();
            (_gather as Later).start(method(:onGathered), GATHER_MS, false);
        }
    }

    // Keep the beacon list sorted by signal, one entry per car.
    private function remember(result as BluetoothLowEnergy.ScanResult, rssi as Number) as Void {
        if (_nearOnly && rssi < NEAR_RSSI) {
            _weak++;
            if (_weak <= 3) {
                BleDebug.add("ignored far Tesla rssi " + rssi.toString() + " (setup needs > " + NEAR_RSSI.toString() + ")");
            }
            return;
        }
        for (var i = 0; i < _cars.size(); i++) {
            if (_cars[i].isSameDevice(result)) {
                if (rssi > _rssi[i]) {
                    _cars = _cars.slice(0, i).addAll(_cars.slice(i + 1, null));
                    _rssi = _rssi.slice(0, i).addAll(_rssi.slice(i + 1, null));
                    break;
                }
                return;
            }
        }
        var at = 0;
        while (at < _rssi.size() && _rssi[at] >= rssi) {
            at++;
        }
        if (at >= MAX_CARS) {
            return;
        }
        BleDebug.add("Tesla beacon #" + (_cars.size() + 1).toString() + " rssi " + rssi.toString());
        _cars = _cars.slice(0, at).add(result).addAll(_cars.slice(at, null));
        _rssi = _rssi.slice(0, at).add(rssi).addAll(_rssi.slice(at, null));
        if (_cars.size() > MAX_CARS) {
            _cars = _cars.slice(0, MAX_CARS);
            _rssi = _rssi.slice(0, MAX_CARS);
        }
    }

    function onGathered() as Void {
        _gather = null;
        if (_device == null && !_closing && _cars.size() > 0) {
            BleDebug.add("picked strongest of " + _cars.size().toString() + " beacons: rssi " + _rssi[0].toString());
            _tried = 0;
            connectTo(_cars[0]);
        }
    }

    private function stopGather() as Void {
        if (_gather != null) {
            (_gather as Later).stop();
            _gather = null;
        }
    }

    private function connectTo(result as BluetoothLowEnergy.ScanResult) as Void {
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        try {
            _device = BluetoothLowEnergy.pairDevice(result);
        } catch (e) {
            BleDebug.add("pairDevice threw: " + e.getErrorMessage());
            _device = null; // e.g. too many paired devices
        }
        if (_device == null) {
            fail("connect");
        } else {
            BleDebug.add("connecting…");
        }
    }

    // The car we reached isn't ours (its key differs, or it doesn't know us).
    // If it was only a beacon guess and there's another, hang up and try that.
    function tryAnother() as Boolean {
        if (_closing || _byName || _tried + 1 >= _cars.size()) {
            return false;
        }
        _tried++;
        BleDebug.add("not this car: trying beacon #" + (_tried + 1).toString() + " rssi " + _rssi[_tried].toString());
        _queue = [];
        _framer.reset();
        _onSent = null;
        _tx = null;
        if (_device != null) {
            _drops++;
            BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
            _device = null;
        }
        connectTo(_cars[_tried]);
        return !_closing;
    }

    function onConnectedStateChanged(device as BluetoothLowEnergy.Device, state as BluetoothLowEnergy.ConnectionState) as Void {
        BleDebug.add("conn state " + state.toString() + (_drops > 0 ? " (old car?)" : "") + (_closing ? " (closing)" : "")
            + (_device == null ? " (no device: stale)" : ""));
        if (_closing || _device == null) {
            // From an earlier attempt (a leftover, or one closed after BACK or a
            // timeout): not about the car we're working on now.
            return;
        }
        if (state == 2) {
            fail("declined"); // CONNECTION_STATE_REJECTED: "Continue" wasn't chosen on the watch's prompt
            return;
        }
        if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            var service = device.getService(_service);
            if (service == null) {
                fail("no_service");
                return;
            }
            _tx = service.getCharacteristic(_toCar);
            var rx = service.getCharacteristic(_fromCar);
            if (_tx == null || rx == null) {
                fail("no_characteristic");
                return;
            }
            var cccd = rx.getDescriptor(BluetoothLowEnergy.cccdUuid());
            if (cccd == null) {
                fail("no_cccd");
                return;
            }
            BleDebug.add("service ok, subscribing");
            try {
                cccd.requestWrite([0x02, 0x00]b); // subscribe (indications), as Tesla's client does
            } catch (e) {
                BleDebug.add("subscribe threw: " + e.getErrorMessage());
                fail("subscribe");
            }
        } else if (_drops > 0) {
            _drops--; // the car we just left, or a leftover we dropped
        } else if (!_closing) {
            fail("disconnected");
        }
    }

    function onDescriptorWrite(descriptor as BluetoothLowEnergy.Descriptor, status as BluetoothLowEnergy.Status) as Void {
        BleDebug.add("subscribe status " + status.toString());
        if (_closing || _device == null) {
            return; // late, from a closed attempt
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            _onReady.invoke();
        } else {
            fail("subscribe");
        }
    }

    // Like send(), then calls onSent once every chunk has been written.
    function sendThen(message as ByteArray, onSent as LinkReady) as Void {
        _onSent = onSent;
        send(message);
    }

    // Send one message (length-prefixed, in chunks, one write at a time).
    function send(message as ByteArray) as Void {
        var wasIdle = _queue.size() == 0;
        if (wasIdle) {
            _txStart = System.getTimer();
        }
        var chunks = Framer.split(message, CHUNK);
        BleDebug.add("tx " + message.size().toString() + "B in " + chunks.size().toString() + " writes");
        _queue.addAll(chunks);
        if (wasIdle) {
            writeNext();
        }
    }

    private function writeNext() as Void {
        if (_queue.size() == 0 || _tx == null) {
            return;
        }
        try {
            (_tx as BluetoothLowEnergy.Characteristic).requestWrite(_queue[0], { :writeType => BluetoothLowEnergy.WRITE_TYPE_WITH_RESPONSE });
        } catch (e) {
            // e.g. the link dropped a moment ago and the system hasn't said so yet
            BleDebug.add("write threw: " + e.getErrorMessage());
            fail("write");
        }
    }

    function onCharacteristicWrite(characteristic as BluetoothLowEnergy.Characteristic, status as BluetoothLowEnergy.Status) as Void {
        if (_closing || _device == null) {
            return; // late, from a closed attempt
        }
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            BleDebug.add("write status " + status.toString() + ", " + _queue.size().toString() + " left");
            fail("write");
            return;
        }
        if (_queue.size() > 0) {
            _queue = _queue.slice(1, null);
            if (_queue.size() == 0) {
                BleDebug.add("tx done in " + ((System.getTimer() - _txStart) / 100 / 10.0).format("%.1f") + "s");
            }
        }
        if (_queue.size() == 0 && _onSent != null) {
            var cb = _onSent as LinkReady;
            _onSent = null;
            cb.invoke();
            return;
        }
        writeNext();
    }

    function onCharacteristicChanged(characteristic as BluetoothLowEnergy.Characteristic, value as ByteArray) as Void {
        if (_closing || _device == null) {
            return; // late, from a closed attempt
        }
        if (_rxChunks == 0) {
            BleDebug.add("rx first chunk " + value.size().toString() + "B: " + Bytes.toHex(value.slice(0, value.size() < 4 ? value.size() : 4)) + "…");
        }
        _rxChunks++;
        _lastRx = System.getTimer();
        if (_framer.pending() == 0) {
            _curStart = _lastRx; // this chunk starts a new message
        }
        var msgs = _framer.push(value);
        _doneStart = _curStart;
        if (msgs.size() > 0 && _framer.pending() > 0) {
            _curStart = _lastRx; // the chunk also began the next message
        }
        if (msgs.size() > 0) {
            BleDebug.add("rx " + msgs.size().toString() + " msg in " + _rxChunks.toString() + " chunks");
            _rxChunks = 0;
        }
        for (var i = 0; i < msgs.size() && !_closing; i++) {
            _onMessage.invoke(msgs[i]);
        }
    }

    private function fail(code as String) as Void {
        if (_closing) {
            return;
        }
        BleDebug.add("link fail: " + code);
        close();
        _onError.invoke(code);
    }

    function close() as Void {
        if (!_closing) {
            BleDebug.add("link close (" + _adverts.toString() + " adverts seen)");
        }
        _closing = true;
        _rxChunks = 0;
        _queue = [];
        _framer.reset();
        _onSent = null;
        stopGather();
        _cars = [];
        _rssi = [];
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        if (_device != null) {
            BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
            _device = null;
        }
        _tx = null;
    }
}
