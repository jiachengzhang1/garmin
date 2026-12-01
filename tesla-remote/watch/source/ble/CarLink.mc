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
    // Part of a message has arrived and more came in the last few seconds.
    // The car's chunks can come ~1 s apart, so a 177-byte reply takes ~9 s.
    function receiving() as Boolean;
};
