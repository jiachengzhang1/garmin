import Toybox.BluetoothLowEnergy;
import Toybox.Lang;

typedef LinkMessage as Method(message as ByteArray) as Void;
typedef LinkError as Method(code as String) as Void;
typedef LinkReady as Method() as Void;

// Bluetooth link to the car (Tesla's BLE transport): find the car by its
// advertised name, connect, subscribe to replies, send length-prefixed
// messages in small chunks, and reassemble replies.
class TeslaBle extends BluetoothLowEnergy.BleDelegate {

    const CHUNK = 20;          // bytes per write (default BLE MTU 23 minus 3)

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
        for (var r = scanResults.next(); r != null; r = scanResults.next()) {
            var result = r as BluetoothLowEnergy.ScanResult;
            var name = result.getDeviceName();
            if (name != null && _name.equals(name) && _device == null) {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
                try {
                    _device = BluetoothLowEnergy.pairDevice(result);
                } catch (e) {
                    _device = null; // e.g. too many paired devices
                }
                if (_device == null) {
                    fail("connect");
                }
                return;
            }
        }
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
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        if (_device != null) {
            BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
            _device = null;
        }
        _tx = null;
    }
}
