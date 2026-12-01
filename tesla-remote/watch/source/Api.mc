import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.WatchUi;

typedef ApiCallback as Method(code as Number, data as Dictionary or Null) as Void;

var gApi as ApiClient or Null = null;

// One shared client for the whole app (not loaded in glance mode).
function getApi() as ApiClient {
    if (gApi == null) {
        gApi = new ApiClient();
    }
    return gApi as ApiClient;
}

// Talks to your server through the phone. One request at a time (Garmin's
// Bluetooth queue is small), so a second request while busy is refused.
class ApiClient {

    // Our own pseudo error codes (Garmin's are negative too, but different).
    static const ERR_BUSY = -9001;
    static const ERR_NO_SERVER = -9002;
    static const ERR_NOT_PAIRED = -9003;

    private var _cb as ApiCallback or Null;
    // One request may wait while another is in flight (e.g. you press Lock
    // while the status is still loading). It is signed when actually sent.
    private var _queued as Array or Null = null;

    function initialize() {
        _cb = null;
    }

    function isBusy() as Boolean {
        return _cb != null;
    }

    const QUEUE_MAX_MS = 10000; // a request that waited longer than this is refused, never sent late

    // Is this caller's request still waiting its turn (so certainly not sent)?
    function isQueued(cb as ApiCallback) as Boolean {
        if (_queued == null) {
            return false;
        }
        var q = (_queued as Array)[5];
        return (q == cb) as Boolean; // same callback object = the same caller
    }

    // Forget this caller's request if it's still waiting (it was never sent).
    function dropQueued(cb as ApiCallback) as Void {
        if (isQueued(cb)) {
            _queued = null;
        }
    }

    function getStatus(cb as ApiCallback) as Void {
        send(Communications.HTTP_REQUEST_METHOD_GET, "GET", "/v1/status", null, "", cb);
    }

    // payload is a small query string like "cmd=set_temp&t=21.5".
    function sendCommand(payload as String, cb as ApiCallback) as Void {
        send(Communications.HTTP_REQUEST_METHOD_POST, "POST", "/v1/commands", { "p" => payload }, payload, cb);
    }

    // Reports a Bluetooth lock/unlock done without the phone: "ev=unlock&at=…".
    function sendEvent(payload as String, cb as ApiCallback) as Void {
        send(Communications.HTTP_REQUEST_METHOD_POST, "POST", "/v1/events", { "p" => payload }, payload, cb);
    }

    // The Bluetooth debug log, a few lines at a time (log only on the server).
    function sendDebug(payload as String, cb as ApiCallback) as Void {
        send(Communications.HTTP_REQUEST_METHOD_POST, "POST", "/v1/debug", { "p" => payload }, payload, cb);
    }

    function getJob(id as String, cb as ApiCallback) as Void {
        send(Communications.HTTP_REQUEST_METHOD_GET, "GET", "/v1/jobs/" + id, null, "", cb);
    }

    // Pairing is the one unsigned call: the 6-digit code is the proof.
    function pair(code as String, cb as ApiCallback) as Void {
        send(Communications.HTTP_REQUEST_METHOD_POST, "POST", "/v1/pair", { "code" => code, "name" => "fr970" }, null, cb);
    }

    private function send(httpMethod as Communications.HttpRequestMethod, methodName as String, path as String,
                          params as Dictionary or Null, signPayload as String or Null,
                          cb as ApiCallback) as Void {
        if (_cb != null) {
            if (_queued == null) {
                _queued = [httpMethod, methodName, path, params, signPayload, cb, System.getTimer()];
            } else {
                cb.invoke(ERR_BUSY, null);
            }
            return;
        }
        if (!System.getDeviceSettings().phoneConnected) {
            cb.invoke(Communications.BLE_CONNECTION_UNAVAILABLE, null);
            return;
        }
        var base = Settings.serverUrl();
        // HTTPS only, so the pairing code and secret can't be read or redirected.
        // Plain http is allowed only for the local test server in the simulator.
        var ok = base.find("https://") == 0 || base.find("http://127.0.0.1") == 0 || base.find("http://localhost") == 0;
        if (!ok || base.find("example.com") != null) {
            cb.invoke(ERR_NO_SERVER, null);
            return;
        }
        var headers = {} as Dictionary<String, String or Number>;
        if (signPayload != null) {
            var auth = Signer.headers(methodName, path, signPayload);
            if (auth == null) {
                cb.invoke(ERR_NOT_PAIRED, null);
                return;
            }
            var keys = auth.keys();
            for (var i = 0; i < keys.size(); i++) {
                headers[keys[i]] = auth[keys[i]] as String;
            }
        }
        if (httpMethod == Communications.HTTP_REQUEST_METHOD_POST) {
            headers["Content-Type"] = Communications.REQUEST_CONTENT_TYPE_JSON;
        }
        _cb = cb;
        Communications.makeWebRequest(base + path, params as Dictionary<Object, Object> or Null, {
            :method => httpMethod,
            :headers => headers,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        }, method(:onResponse));
    }

    function onResponse(code as Number, data as Dictionary or String or PersistedContent.Iterator or Null) as Void {
        var cb = _cb;
        _cb = null;
        if (cb != null) {
            cb.invoke(code, (data instanceof Dictionary) ? data as Dictionary<Object, Object> : null);
        }
        if (_cb == null && _queued != null) {
            var q = _queued as Array;
            _queued = null;
            if (System.getTimer() - (q[6] as Number) > QUEUE_MAX_MS) {
                // Waited too long behind a slow request: what you pressed back
                // then must not go out now (it would be signed as fresh).
                (q[5] as ApiCallback).invoke(ERR_BUSY, null);
                return;
            }
            send(q[0] as Communications.HttpRequestMethod, q[1] as String, q[2] as String,
                 q[3] as Dictionary or Null, q[4] as String or Null, q[5] as ApiCallback);
        }
    }
}

// Turns any failure into plain words: a short title (fits one line on the
// home screen) and, where it helps, a hint saying what to do about it.
module Errors {

    // The phone isn't there, or the Bluetooth link to it failed.
    function isPhone(code as Number) as Boolean {
        return code == Communications.BLE_CONNECTION_UNAVAILABLE || code == Communications.BLE_QUEUE_FULL ||
               code == Communications.BLE_HOST_TIMEOUT || code == Communications.BLE_SERVER_TIMEOUT ||
               code == Communications.BLE_ERROR || code == Communications.BLE_NO_DATA ||
               code == Communications.BLE_REQUEST_CANCELLED || code == Communications.REQUEST_CONNECTION_DROPPED;
    }

    function str(id as ResourceId) as String {
        return WatchUi.loadResource(id) as String;
    }

    function http(code as Number, data as Dictionary or Null) as String {
        var e = (data != null && data["e"] instanceof String) ? data["e"] as String : "";
        var id = Rez.Strings.ErrUnknown;
        if (code == Communications.BLE_CONNECTION_UNAVAILABLE) {
            id = Rez.Strings.ErrNoPhone;
        } else if (code == Communications.BLE_HOST_TIMEOUT || code == Communications.BLE_SERVER_TIMEOUT) {
            id = Rez.Strings.ErrPhoneSilent;
        } else if (isPhone(code)) {
            id = Rez.Strings.ErrPhoneLink;
        } else if (code == Communications.NETWORK_REQUEST_TIMED_OUT) {
            id = Rez.Strings.ErrTimeout;
        } else if (code == Communications.SECURE_CONNECTION_REQUIRED) {
            id = Rez.Strings.ErrNeedHttps;
        } else if (code == ApiClient.ERR_BUSY) {
            id = Rez.Strings.ErrBusy;
        } else if (code == ApiClient.ERR_NO_SERVER) {
            id = Rez.Strings.ErrNoServer;
        } else if (code == ApiClient.ERR_NOT_PAIRED) {
            id = Rez.Strings.ErrRePair;
        } else if (code == 401) {
            id = e.equals("clock") ? Rez.Strings.ErrClock : Rez.Strings.ErrRePair;
        } else if (code == 403) {
            if (e.equals("bad_code")) {
                id = Rez.Strings.ErrBadCode;
            } else if (e.equals("locked")) {
                id = Rez.Strings.ErrPairLocked;
            } else if (e.equals("no_pairing")) {
                id = Rez.Strings.ErrNoPairing;
            } else {
                id = Rez.Strings.ErrDisabled;
            }
        } else if (code == 429) {
            id = Rez.Strings.ErrRateLimited;
        } else if (code >= 500) {
            id = Rez.Strings.ErrServer;
        }
        var text = str(id);
        if (id == Rez.Strings.ErrUnknown || id == Rez.Strings.ErrPhoneLink) {
            text += " (" + code.toString() + ")"; // helps troubleshooting
        }
        return text;
    }

    // What to do about it, or null when the title says it all.
    function hint(code as Number, data as Dictionary or Null) as String or Null {
        var e = (data != null && data["e"] instanceof String) ? data["e"] as String : "";
        var id = null;
        if (code == Communications.BLE_CONNECTION_UNAVAILABLE) {
            id = Rez.Strings.HintNoPhone;
        } else if (code == Communications.BLE_HOST_TIMEOUT || code == Communications.BLE_SERVER_TIMEOUT) {
            id = Rez.Strings.HintPhoneSilent;
        } else if (isPhone(code)) {
            id = Rez.Strings.HintRetry;
        } else if (code == Communications.NETWORK_REQUEST_TIMED_OUT) {
            id = Rez.Strings.HintInternet;
        } else if (code == Communications.SECURE_CONNECTION_REQUIRED || code == ApiClient.ERR_NO_SERVER) {
            id = Rez.Strings.HintServerUrl;
        } else if (code == ApiClient.ERR_NOT_PAIRED || (code == 401 && !e.equals("clock"))) {
            id = Rez.Strings.HintRePair;
        } else if (code == 401) {
            id = Rez.Strings.HintClock;
        } else if (code == 403) {
            id = (e.equals("bad_code") || e.equals("no_pairing")) ? Rez.Strings.HintNewCode
                : (e.equals("locked") ? Rez.Strings.HintWait : Rez.Strings.HintDisabled);
        } else if (code == 429) {
            id = Rez.Strings.HintWait;
        } else if (code >= 500) {
            id = Rez.Strings.HintServer;
        } else if (code != ApiClient.ERR_BUSY) {
            id = Rez.Strings.HintRetry;
        }
        return id != null ? str(id as ResourceId) : null;
    }

    // Errors only you can fix (re-pair, settings, clock): keep them on screen.
    function needsAction(code as Number) as Boolean {
        return code == 401 || code == ApiClient.ERR_NO_SERVER || code == ApiClient.ERR_NOT_PAIRED ||
               code == Communications.SECURE_CONNECTION_REQUIRED;
    }

    // The request certainly never left the watch: no phone link, the phone's
    // queue full, our own checks (busy, no server, not paired).
    function neverSent(code as Number) as Boolean {
        return code == Communications.BLE_CONNECTION_UNAVAILABLE || code == Communications.BLE_QUEUE_FULL ||
               code == ApiClient.ERR_BUSY || code == ApiClient.ERR_NO_SERVER || code == ApiClient.ERR_NOT_PAIRED;
    }

    // No usable answer from the server (the above, or no internet, timeouts,
    // 5xx). It MAY still have reached the server: only lock switches then
    // (see Lock.phoneMayHandOver). A refusal the server made (4xx: revoked,
    // not allowed, too many) is never one.
    function neverReached(code as Number) as Boolean {
        return (code < 0 && code != Communications.SECURE_CONNECTION_REQUIRED) || code == 0 || code >= 500;
    }

    // A failed job whose command most likely never reached the car (car didn't
    // wake / no signal, Tesla login, the server's key missing, may-have-run).
    // Not: "disabled" or "expired" (the server's own rules) or bad arguments.
    function jobCanHandOver(e as String) as Boolean {
        return e.equals("asleep") || e.equals("maybe") || e.equals("tesla_auth") ||
               e.equals("key_missing") || e.equals("failed");
    }

    // Job error codes from server/internal/worker.
    function job(e as String) as String {
        var id = Rez.Strings.ErrFailed;
        if (e.equals("asleep")) {
            id = Rez.Strings.ErrAsleep;
        } else if (e.equals("key_missing")) {
            id = Rez.Strings.ErrKeyMissing;
        } else if (e.equals("tesla_auth")) {
            id = Rez.Strings.ErrTeslaAuth;
        } else if (e.equals("maybe")) {
            id = Rez.Strings.ErrMaybe;
        } else if (e.equals("disabled")) {
            id = Rez.Strings.ErrDisabled;
        } else if (e.equals("expired")) {
            id = Rez.Strings.ErrExpired;
        }
        return str(id);
    }

    function jobHint(e as String) as String {
        var id = Rez.Strings.HintRefused;
        if (e.equals("asleep")) {
            id = Rez.Strings.HintAsleep;
        } else if (e.equals("key_missing")) {
            id = Rez.Strings.HintKeyMissing;
        } else if (e.equals("tesla_auth")) {
            id = Rez.Strings.HintTeslaAuth;
        } else if (e.equals("maybe")) {
            id = Rez.Strings.HintMaybe;
        } else if (e.equals("disabled")) {
            id = Rez.Strings.HintDisabled;
        } else if (e.equals("expired")) {
            id = Rez.Strings.HintExpired;
        }
        return str(id);
    }
}
