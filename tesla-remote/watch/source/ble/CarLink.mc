import Toybox.Lang;

// What BleKey needs from "the line to the car". The watch build uses
// TeslaBle (real Bluetooth, source-real/); the simulator build uses a
// pretend car (source-sim/), so the Bluetooth screens can be reviewed
// without a Tesla. newCarLink() picks the right one at build time.
typedef CarLink as interface {
    // nearOnly: before the car is known (setup), only accept a car right next to the watch.
    function start(localName as String, nearOnly as Boolean) as Void;
    function send(message as ByteArray) as Void;
    function sendThen(message as ByteArray, onSent as LinkReady) as Void;
    function close() as Void;
    // This car isn't ours: try the next one found, if any (true = trying).
    function tryAnother() as Boolean;
    // A car was found and is being connected (so a timeout isn't "not found").
    function found() as Boolean;
    // The line is busy: still sending, or the car sent something in the last
    // few seconds. On the watch the car's 20-byte chunks come ~1 s apart, so
    // a 177-byte reply takes ~9 s; BleKey keeps waiting while this is true.
    function active() as Boolean;
    // System.getTimer() when the first chunk of the message just delivered
    // arrived. The car stamps its clock when it starts sending, so this (not
    // the last chunk, ~9 s later) is when that clock reading was true.
    function messageStartedAt() as Number;
};
