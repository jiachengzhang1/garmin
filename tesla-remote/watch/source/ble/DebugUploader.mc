import Toybox.Lang;
import Toybox.System;

// Sends the Bluetooth debug log to your server through the phone, a chunk
// at a time, whenever the phone is connected and the app isn't using it.
// Read it on the computer with `make -C tesla-remote watch-log`.
// It never gets in the way: it only starts when no other request is running
// (a Lock press then waits at most one small upload), and stops at the first
// problem until the next try.
class DebugUploader {

    const CHUNK_LINES = 40;
    const CHUNK_CHARS = 1400; // the server takes 1800; JSON escaping adds a little
    const GAP_MS = 1500;      // between chunks, and between "busy, try again" checks
    const MAX_WAITS = 20;     // phone busy this many times in a row: try next time

    private var _sending as Boolean = false;
    private var _count as Number = 0;  // lines in the chunk on its way
    private var _later as Later or Null = null;
    private var _waits as Number = 0;
    private var _stopped as Boolean = false;

    function initialize() {
    }

    // Send what's waiting, soon. Safe to call often.
    function flush() as Void {
        if (_stopped || _sending || _later != null || BleDebug.unsentCount() == 0) {
            return;
        }
        _waits = 0;
        schedule();
    }

    private function schedule() as Void {
        _later = new Later();
        (_later as Later).start(method(:sendNext), GAP_MS, false);
    }

    function sendNext() as Void {
        _later = null;
        if (_sending || !System.getDeviceSettings().phoneConnected || !Settings.isPaired()) {
            return;
        }
        if (getApi().isBusy()) {
            _waits++;
            if (_waits < MAX_WAITS) {
                schedule();
            }
            return;
        }
        var chunk = BleDebug.nextUnsent(CHUNK_LINES, CHUNK_CHARS);
        if (chunk.size() == 0) {
            return;
        }
        var p = DebugUploader.ascii(chunk[0]);
        for (var i = 1; i < chunk.size(); i++) {
            p += "\n" + DebugUploader.ascii(chunk[i]);
        }
        _sending = true;
        _count = chunk.size();
        getApi().sendDebug(p, method(:onSent));
    }

    // Printable ASCII only ("…" becomes "..."): the signature covers exact
    // bytes, and the server keeps only these characters anyway. (Tested.)
    static function ascii(s as String) as String {
        var cs = s.toCharArray();
        var out = "";
        for (var i = 0; i < cs.size(); i++) {
            var n = cs[i].toNumber();
            if (n >= 0x20 && n <= 0x7e) {
                out += cs[i].toString();
            } else if (n == 0x2026) {
                out += "...";
            } else {
                out += "?";
            }
        }
        return out;
    }

    function onSent(code as Number, data as Dictionary or Null) as Void {
        _sending = false;
        if (code == 401) {
            // Signature refused: retrying would only fill your inbox with
            // "auth rejected" alerts. Stop until the app restarts.
            _stopped = true;
            return;
        }
        // 200 = logged; 400 = the server will never take this chunk: drop it.
        // Anything else (no phone, 404 from an older server, 429): keep it.
        if (code == 200 || code == 400) {
            BleDebug.markSent(_count);
            if (BleDebug.unsentCount() > 0) {
                _waits = 0;
                schedule();
            }
        }
    }
}

var gDebugUploader as DebugUploader or Null = null;

function debugUploader() as DebugUploader {
    if (gDebugUploader == null) {
        gDebugUploader = new DebugUploader();
    }
    return gDebugUploader as DebugUploader;
}
