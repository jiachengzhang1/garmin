import Toybox.Lang;

// Key edition: there's no server, so the debug log and Bluetooth reports
// stay on the watch. These do nothing (the phone edition sends them).
class DebugUploader {
    function initialize() {
    }
    function flush() as Void {
    }
}

class BleLogSender {
    function initialize() {
    }
    function flush() as Void {
    }
    function isSending() as Boolean {
        return false;
    }
}

var gDebugUploader as DebugUploader = new DebugUploader();
var gBleLogSender as BleLogSender = new BleLogSender();

function debugUploader() as DebugUploader {
    return gDebugUploader;
}

function bleLogSender() as BleLogSender {
    return gBleLogSender;
}
