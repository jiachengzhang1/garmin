import Toybox.BluetoothLowEnergy;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// "Scan test": listens for 10 s and shows what the watch's Bluetooth sees
// near the car. Read-only: it never connects or sends anything.
class BleScanProbe extends BluetoothLowEnergy.BleDelegate {

    const MAX_SEEN = 60;

    var seen as Array<BluetoothLowEnergy.ScanResult> = [];
    var named as Number = 0;       // devices whose name the watch could read
    var beacons as Number = 0;     // Tesla beacons (cars)
    var bestRssi as Number = -999; // strongest Tesla beacon
    var ourName as Boolean = false; // our car's name seen
    var otherTeslaNames as Number = 0; // "S…C" names that aren't ours
    var scanError as Boolean = false;

    private var _name as String;

    function initialize(ourCarName as String) {
        BleDelegate.initialize();
        _name = ourCarName;
    }

    function onScanStateChange(state as BluetoothLowEnergy.ScanState, status as BluetoothLowEnergy.Status) as Void {
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            scanError = true;
        }
    }

    function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        for (var r = scanResults.next(); r != null; r = scanResults.next()) {
            var result = r as BluetoothLowEnergy.ScanResult;
            var raw = result.getRawData();
            var name = result.getDeviceName();
            if (name == null) {
                name = TeslaAdv.nameIn(raw);
            }
            if (name != null && _name.equals(name)) {
                ourName = true;
            }
            var isNew = true;
            for (var i = 0; i < seen.size() && isNew; i++) {
                isNew = !seen[i].isSameDevice(result);
            }
            if (TeslaAdv.hasTeslaBeacon(raw) && result.getRssi() > bestRssi) {
                bestRssi = result.getRssi();
            }
            if (!isNew || seen.size() >= MAX_SEEN) {
                continue;
            }
            seen.add(result);
            if (name != null) {
                named++;
                var n = name as String;
                if (!_name.equals(n) && n.length() == 18 && "S".equals(n.substring(0, 1))) {
                    otherTeslaNames++;
                }
            }
            if (TeslaAdv.hasTeslaBeacon(raw)) {
                beacons++;
            }
        }
    }
}

class BleScanView extends WatchUi.View {

    const SECONDS = 10;

    private var _probe as BleScanProbe or Null = null;
    private var _left as Number = SECONDS;
    private var _tick as Later = new Later();
    private var _noVin as Boolean = false;
    private var _stopped as Boolean = false;

    function initialize() {
        View.initialize();
    }

    function onShow() as Void {
        if (_probe != null) {
            // Back after a notification or prompt covered it: carry on scanning.
            if (_left > 0) {
                BluetoothLowEnergy.setDelegate(_probe as BleScanProbe);
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
                _tick.start(method(:onTick), 1000, true);
            }
            return;
        }
        var vin = BleKeyStore.vin();
        if (vin == null) {
            _noVin = true;
            return;
        }
        if (gBle != null) {
            (gBle as BleKey).cancel(); // one Bluetooth user at a time
        }
        BleDebug.mark("scan test");
        TeslaBle.dropLeftovers();
        var p = new BleScanProbe(TeslaProto.localName(vin as String));
        _probe = p;
        BluetoothLowEnergy.setDelegate(p);
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        _tick.start(method(:onTick), 1000, true);
    }

    function onTick() as Void {
        _left--;
        if (_left <= 0) {
            stop();
        }
        WatchUi.requestUpdate();
    }

    function stop() as Void {
        _tick.stop();
        if (_probe != null && !_stopped) {
            _stopped = true;
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            var p = _probe as BleScanProbe;
            BleDebug.add("scan test: " + p.seen.size().toString() + " devices (" + p.named.toString() + " named), "
                + p.beacons.toString() + " Tesla beacons best " + p.bestRssi.toString() + ", our name "
                + (p.ourName ? "SEEN" : "not seen") + ", other Tesla names " + p.otherTeslaNames.toString()
                + (p.scanError ? ", SCAN ERROR" : ""));
            debugUploader().flush();
        }
    }

    // Covered (notification, prompt) or left: pause; onShow resumes it.
    function onHide() as Void {
        _tick.stop();
        if (_probe != null && !_stopped) {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        }
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Screen.c(Graphics.COLOR_BLUE), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.15, Graphics.FONT_SMALL, BleUi.str(Rez.Strings.BtScan), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (_noVin || _probe == null) {
            Draw.wrapped(dc, BleUi.str(Rez.Strings.BtErrNoVin), Graphics.FONT_XTINY, (h * 0.5).toNumber(), (w * 0.72).toNumber(), Graphics.COLOR_WHITE);
            return;
        }
        var p = _probe as BleScanProbe;
        var lines = [
            [BleUi.str(Rez.Strings.BtScanDevices), p.seen.size().toString() + " (" + p.named.toString() + " " + BleUi.str(Rez.Strings.BtScanNamed) + ")"],
            [BleUi.str(Rez.Strings.BtScanTeslas), p.beacons.toString() + (p.beacons > 0 ? "  " + p.bestRssi.toString() + " dBm" : "")],
            [BleUi.str(Rez.Strings.BtScanYourName), BleUi.str(p.ourName ? Rez.Strings.BtScanYes : Rez.Strings.BtScanNo)],
            [BleUi.str(Rez.Strings.BtScanOtherNames), p.otherTeslaNames.toString()]
        ];
        var y = h * 0.3;
        for (var i = 0; i < lines.size(); i++) {
            dc.setColor(Screen.c(Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, y, Graphics.FONT_XTINY, lines[i][0] as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Screen.c(Graphics.COLOR_WHITE), Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, y + h * 0.055, Graphics.FONT_TINY, lines[i][1] as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            y += h * 0.125;
        }
        var foot = p.scanError ? BleUi.str(Rez.Strings.BtScanError)
            : (_left > 0 ? Lang.format(BleUi.str(Rez.Strings.BtScanLeft), [_left]) : BleUi.str(Rez.Strings.BtScanDone));
        dc.setColor(Screen.c(p.scanError ? Graphics.COLOR_RED : Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.84, Graphics.FONT_XTINY, foot, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}
