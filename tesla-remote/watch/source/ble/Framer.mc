import Toybox.Lang;

// Tesla's Bluetooth framing: each message is a 2-byte big-endian length, then
// the bytes. Bluetooth carries it in small chunks; this splits and rejoins.
class Framer {

    const MAX_MESSAGE = 1024; // Tesla's limit

    private var _inbuf as ByteArray = []b;
    private var _curStart as Number = 0;            // when the message in _inbuf began
    private var _starts as Array<Number> = [];       // start of each message the last push returned

    function initialize() {
    }

    // One message → chunks of at most `chunk` bytes, ready to write in order.
    static function split(message as ByteArray, chunk as Number) as Array<ByteArray> {
        var framed = [(message.size() >> 8) & 0xFF, message.size() & 0xFF]b;
        framed.addAll(message);
        var out = [] as Array<ByteArray>;
        for (var i = 0; i < framed.size(); i += chunk) {
            var end = i + chunk < framed.size() ? i + chunk : framed.size();
            out.add(framed.slice(i, end));
        }
        return out;
    }

    // Add received bytes; returns every message completed by them (often none).
    function push(bytes as ByteArray) as Array<ByteArray> {
        return pushAt(bytes, 0);
    }

    // Same, noting `at` (System.getTimer()) as the arrival time of these bytes,
    // so starts() can say when each returned message began to arrive.
    function pushAt(bytes as ByteArray, at as Number) as Array<ByteArray> {
        if (_inbuf.size() == 0) {
            _curStart = at; // these bytes begin a new message
        }
        _starts = [] as Array<Number>;
        _inbuf.addAll(bytes);
        var done = [] as Array<ByteArray>;
        while (_inbuf.size() >= 2) {
            var len = ((_inbuf[0] & 0xFF) << 8) | (_inbuf[1] & 0xFF);
            if (len > MAX_MESSAGE) {
                _inbuf = []b; // garbage: drop it
                break;
            }
            if (_inbuf.size() < 2 + len) {
                break; // wait for the rest
            }
            done.add(_inbuf.slice(2, 2 + len));
            _starts.add(_curStart);
            _inbuf = _inbuf.slice(2 + len, null);
            _curStart = at; // whatever follows began in these bytes
        }
        return done;
    }

    // When each message returned by the last pushAt began to arrive.
    function starts() as Array<Number> {
        return _starts;
    }

    // A message addressed to us is part-way in: replies to us start with
    // field 6 (to_destination, byte 0x32). The car's 31-byte chatter starts
    // with 0x1a, so it never counts.
    function replyInProgress() as Boolean {
        return _inbuf.size() >= 3 && (_inbuf[2] & 0xFF) == 0x32;
    }

    // Bytes of a message still being received (0 = between messages).
    function pending() as Number {
        return _inbuf.size();
    }

    function reset() as Void {
        _inbuf = []b;
    }
}
