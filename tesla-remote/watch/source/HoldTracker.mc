import Toybox.Lang;
import Toybox.Timer;
import Toybox.WatchUi;

// "Hold to confirm": progress fills over about one second while START is held.
// Letting go early cancels. Used for Unlock and Open charge port.
class HoldTracker {

    var progress as Float = 0.0;
    private var _timer as Timer.Timer or Null = null;
    private var _onDone as Method() as Void;

    function initialize(onDone as Method() as Void) {
        _onDone = onDone;
    }

    function isHolding() as Boolean {
        return _timer != null;
    }

    function begin() as Void {
        stop();
        progress = 0.0;
        _timer = new Timer.Timer();
        (_timer as Timer.Timer).start(method(:tick), 50, true);
    }

    // Returns true if the hold completed.
    function end() as Boolean {
        var done = progress >= 1.0;
        stop();
        if (!done) {
            progress = 0.0;
            WatchUi.requestUpdate();
        }
        return done;
    }

    function tick() as Void {
        progress += 0.055; // ~0.9 s to fill
        if (progress >= 1.0) {
            progress = 1.0;
            stop();
            _onDone.invoke();
        }
        WatchUi.requestUpdate();
    }

    function stop() as Void {
        if (_timer != null) {
            (_timer as Timer.Timer).stop();
            _timer = null;
        }
    }
}
