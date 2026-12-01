import Toybox.Lang;

// Phone edition only.
// Sends the waiting reports one at a time. Stops at the first network
// problem and tries again next time the status loads.
class BleLogSender {

    private var _sending as Boolean = false;

    function initialize() {
    }

    function isSending() as Boolean {
        return _sending;
    }

    function flush() as Void {
        if (_sending) {
            return;
        }
        var p = BleLog.nextPayload();
        if (p == null) {
            return;
        }
        _sending = true;
        getApi().sendEvent(p as String, method(:onSent));
    }

    function onSent(code as Number, data as Dictionary or Null) as Void {
        _sending = false;
        // 200 = recorded; 400 = the server will never take it (e.g. too old): drop it.
        if (code == 200 || code == 400) {
            BleLog.dropFirst();
            flush();
        }
    }
}

var gBleLogSender as BleLogSender or Null = null;

function bleLogSender() as BleLogSender {
    if (gBleLogSender == null) {
        gBleLogSender = new BleLogSender();
    }
    return gBleLogSender as BleLogSender;
}
