import Toybox.Lang;

// Watch build: the real Bluetooth link to the car.
function newCarLink(onReady as LinkReady, onMessage as LinkMessage, onError as LinkError) as CarLink {
    return new TeslaBle(onReady, onMessage, onError);
}
