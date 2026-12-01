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

    private static var _profileReady as Boolean = false;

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
    private var _dropOne as Boolean = false;   // ignore the old car's disconnect

    function initialize(onReady as LinkReady, onMessage as LinkMessage, onError as LinkError) {
        BleDelegate.initialize();
        _service = BluetoothLowEnergy.stringToUuid("00000211-b2d1-43f0-9b88-960cebf8b91e");
        _toCar = BluetoothLowEnergy.stringToUuid("00000212-b2d1-43f0-9b88-960cebf8b91e");
        _fromCar = BluetoothLowEnergy.stringToUuid("00000213-b2d1-43f0-9b88-960cebf8b91e");
        _onReady = onReady;
        _onMessage = onMessage;
        _onError = onError;
    }

    function start(localName as String) as Void {
        _name = localName;
        _closing = false;
        _cars = [];
        _rssi = [];
        _tried = 0;
        _byName = false;
        _dropOne = false;
        BluetoothLowEnergy.setDelegate(self);
        if (_profileReady) {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            return;
        }
        BluetoothLowEnergy.registerProfile({
            :uuid => _service,
            :characteristics => [
                { :uuid => _toCar, :descriptors => [] },
                { :uuid => _fromCar, :descriptors => [BluetoothLowEnergy.cccdUuid()] }
            ]
        });
    }

    function onProfileRegister(uuid as BluetoothLowEnergy.Uuid, status as BluetoothLowEnergy.Status) as Void {
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            _profileReady = true;
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } else {
            fail("profile");
        }
    }

    function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        if (_device != null || _closing) {
            return;
        }
        for (var r = scanResults.next(); r != null; r = scanResults.next()) {
            var result = r as BluetoothLowEnergy.ScanResult;
            var kind = TeslaAdv.classify(result.getDeviceName(), result.getRawData(), _name);
            if (kind == TeslaAdv.OURS) {
                _byName = true;
                stopGather();
                connectTo(result);
                return;
            } else if (kind == TeslaAdv.BEACON) {
                remember(result, result.getRssi());
            }
        }
        if (_cars.size() > 0 && _gather == null) {
            _gather = new Later();
            (_gather as Later).start(method(:onGathered), GATHER_MS, false);
        }
    }

    // Keep the beacon list sorted by signal, one entry per car.
    private function remember(result as BluetoothLowEnergy.ScanResult, rssi as Number) as Void {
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
            _device = null; // e.g. too many paired devices
        }
        if (_device == null) {
            fail("connect");
        }
    }

    // The car we reached isn't ours (its key differs, or it doesn't know us).
    // If it was only a beacon guess and there's another, hang up and try that.
    function tryAnother() as Boolean {
        if (_closing || _byName || _tried + 1 >= _cars.size()) {
            return false;
        }
        _tried++;
        _queue = [];
        _framer.reset();
        _onSent = null;
        _tx = null;
        if (_device != null) {
            _dropOne = true;
            BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
            _device = null;
        }
        connectTo(_cars[_tried]);
        return !_closing;
    }

    function onConnectedStateChanged(device as BluetoothLowEnergy.Device, state as BluetoothLowEnergy.ConnectionState) as Void {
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
            cccd.requestWrite([0x02, 0x00]b); // subscribe (indications), as Tesla's client does
        } else if (_dropOne) {
            _dropOne = false; // the car we just left
        } else if (!_closing) {
            fail("disconnected");
        }
    }

    function onDescriptorWrite(descriptor as BluetoothLowEnergy.Descriptor, status as BluetoothLowEnergy.Status) as Void {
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
        _queue.addAll(Framer.split(message, CHUNK));
        if (wasIdle) {
            writeNext();
        }
    }

    private function writeNext() as Void {
        if (_queue.size() == 0 || _tx == null) {
            return;
        }
        (_tx as BluetoothLowEnergy.Characteristic).requestWrite(_queue[0], { :writeType => BluetoothLowEnergy.WRITE_TYPE_WITH_RESPONSE });
    }

    function onCharacteristicWrite(characteristic as BluetoothLowEnergy.Characteristic, status as BluetoothLowEnergy.Status) as Void {
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            fail("write");
            return;
        }
        if (_queue.size() > 0) {
            _queue = _queue.slice(1, null);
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
        var msgs = _framer.push(value);
        for (var i = 0; i < msgs.size() && !_closing; i++) {
            _onMessage.invoke(msgs[i]);
        }
    }

    private function fail(code as String) as Void {
        if (_closing) {
            return;
        }
        close();
        _onError.invoke(code);
    }

    function close() as Void {
        _closing = true;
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
