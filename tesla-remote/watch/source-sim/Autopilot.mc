import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Simulator only, and only in the device sweep's autopilot build
// (tools/test-devices.sh; every other build excludes `autopilot`):
// as soon as the key edition opens, run the whole Bluetooth key against the
// pretend car (set up, check, read the lock state, lock, unlock) under this
// watch's REAL app memory limit, and print the peak memory used:
//   AUTOPILOT ok peak=97 limit=123 KB   or   AUTOPILOT FAIL at <step> ...
(:autopilot)
class Autopilot {
    private var _steps as Array<Symbol> = [:addKey, :check, :status, :lock, :unlock];
    private var _i as Number = 0;
    private var _peak as Number = 0;
    private var _probe as Later or Null = null;

    function initialize() {
    }

    function start() as Void {
        _probe = new Later();
        (_probe as Later).start(method(:sample), 50, true);
        next();
    }

    function sample() as Void {
        var used = System.getSystemStats().usedMemory;
        if (used > _peak) {
            _peak = used;
        }
    }

    function next() as Void {
        sample();
        if (_i >= _steps.size()) {
            report("ok", "");
            return;
        }
        var k = bleKey();
        if (k == null) {
            report("FAIL", "no VIN");
            return;
        }
        (k as BleKey).run(_steps[_i], method(:onStep), method(:onDone), 30000);
    }

    function onStep(step as Symbol) as Void {
        sample();
    }

    function onDone(ok as Boolean, code as String) as Void {
        sample();
        if (!ok) {
            report("FAIL", "at " + BleDebug.sym(_steps[_i]) + ": " + code);
            return;
        }
        _i++;
        next();
    }

    private function report(result as String, detail as String) as Void {
        if (_probe != null) {
            (_probe as Later).stop();
            _probe = null;
        }
        var st = System.getSystemStats();
        System.println("AUTOPILOT " + result + " peak=" + (_peak / 1024).toString() + " limit=" +
            (st.totalMemory / 1024).toString() + " KB " + detail);
        if (result.equals("ok")) {
            _gallery = new Later();
            (_gallery as Later).start(method(:galleryNext), 4000, true);
        }
    }

    // Then show every other screen in turn, 4 s each, for screen checks on
    // this watch ("GALLERY n" in the log marks each one).
    private var _gallery as Later or Null = null;
    private var _shot as Number = 0;

    function galleryNext() as Void {
        _shot++;
        var lock = WatchUi.loadResource(Rez.Strings.PressToLock) as String;
        var v = null;
        if (_shot == 1 || _shot == 2 || _shot == 3) {
            var s = new BleSetupView(false, 1);
            s.state = _shot == 1 ? BleSetupView.INTRO : (_shot == 2 ? BleSetupView.TAP : BleSetupView.READY);
            v = s;
        } else if (_shot >= 4 && _shot <= 6) {
            var p = new ProgressView(lock);
            p.setRoute(:ble);
            if (_shot == 4) {
                p.setStep(ProgressView.STEP_TALKING, null);
            } else if (_shot == 5) {
                p.setStep(ProgressView.STEP_DONE, null);
            } else {
                p.setFailure(WatchUi.loadResource(Rez.Strings.HintBtNotFound) as String, false);
                p.setStep(ProgressView.STEP_FAILED, WatchUi.loadResource(Rez.Strings.BtErrNotFound) as String);
            }
            v = p;
        } else if (_shot == 7) {
            v = new InfoView(WatchUi.loadResource(Rez.Strings.BtSafety) as String,
                WatchUi.loadResource(Rez.Strings.BtSafetyBody) as String, false);
        } else {
            (_gallery as Later).stop();
            _gallery = null;
            System.println("GALLERY done");
            return;
        }
        if (_shot == 1) {
            WatchUi.pushView(v as WatchUi.View, new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_IMMEDIATE);
        } else {
            WatchUi.switchToView(v as WatchUi.View, new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_IMMEDIATE);
        }
        System.println("GALLERY " + _shot.toString());
    }
}

(:autopilot)
var gAutopilot as Autopilot or Null = null;

(:autopilot)
function startAutopilot() as Void {
    gAutopilot = new Autopilot();
    (gAutopilot as Autopilot).start();
}
