# Watch Key for Tesla (key edition, for friends)

A second app built from the same code as Tesla Remote, made to share. It turns a Garmin watch
into a **Bluetooth key for the wearer's own car**: lock and unlock standing next to it, no phone
needed. Nothing else.

| | Tesla Remote (yours) | Watch Key for Tesla (friends) |
|---|---|---|
| Lock / unlock next to the car (Bluetooth) | ✅ | ✅ |
| Remote lock, climate, charging, Sentry (phone + server) | ✅ | ❌ |
| Needs a server, Tesla developer account, AWS | Yes (yours) | **No** |
| Watch permissions | Internet (via phone) + Bluetooth | **Bluetooth only** |
| Who can install it | Only you (private beta) | Anyone, once published |
| App id | `manifest.xml` | `manifest-key.xml` (different app) |

It can't reach you or your car: it has no internet permission, no server address and no pairing.
Each watch makes its own key and is added to its own car with that car's key card.

## Which cars

Model 3 (tested on a 2023), Model Y, Model S and X from 2021, and Cybertruck use the same
Bluetooth key protocol, so they should all work; only the Model 3 is tested so far. **Model S and
X made before 2021 don't support it.** Details and sources:
[README → Which Teslas?](../../README.md#which-teslas)

## Which watches

**113 Garmin watches**: those whose Connect IQ (3.1 or newer) lets apps use Bluetooth. Each was
built and, in Garmin's simulator, ran the whole key flow (set up, check, read, lock, unlock)
against a **pretend car** under its own memory limit (`make test-devices`). The simulator has no
real Bluetooth, so that proves the app fits and runs, not the radio link. Screens were checked
on 7 representative watches of each shape and size: round 208–454 px, rectangular (Venu Sq,
Venu X1) and black-and-white (Instinct E). Only the Forerunner 970 has been used at a real car.

| Family | Models |
|---|---|
| Forerunner | 55, 70, 165, 170, 245, 255, 265, 570, 645 Music, 745, 945, 955, 965, 970 (incl. Music/LTE/S) |
| fēnix / epix / quatix / tactix | fēnix 5 Plus/5S Plus/5X Plus, 6, 7, 8, 9 (all sizes, Pro, Solar), fēnix E; epix (Gen 2), epix Pro |
| Venu / vívoactive | Venu (incl. Mercedes-Benz), Venu 2/2 Plus/2S, 3/3S, 4, Sq Music, Sq 2 Music, X1; vívoactive 3 Music, 4, 4S, 5, 6 |
| Instinct | Instinct 3 (AMOLED and Solar), Instinct Crossover AMOLED, Instinct E |
| Outdoor & specialist | Enduro, Enduro 3, 4; MARQ (all gens); Descent Mk2, Mk3, G2; D2 Air, Mach; Approach S50, S70, S72; Legacy Hero/Saga editions |

Exact list: `watch/manifest-key.xml`. **Not supported:**
- no Bluetooth for apps: fēnix 5/5S/5X, fēnix Chronos, Forerunner 645 and 935, Venu Sq and Sq 2
  (non-Music), Descent Mk1, D2 Delta;
- not enough memory: the 96 KB black-and-white Instinct 2/2S/2X, Instinct Crossover and Descent G1;
- no elliptic-curve crypto: vívoactive 3 (non-Music).

## For a friend: set it up once (5 minutes, in the car)

1. Install **Watch Key for Tesla** from the Connect IQ Store.
2. In the **Garmin Connect** app on the phone: the watch → Apps → Watch Key for Tesla →
   **Settings** → **Car VIN**. The VIN is on the windscreen (driver's side) or in the Tesla app.
   ✅ The watch now shows *Set up key*.
3. Sit in the car with the **key card** (or key fob). On the watch press **START** (*Set up key*) → **START**.
   If the watch asks *"Unknown BLE will use an open connection"*, choose **Continue**.
4. **Tap the key card** (or key fob) on the console, then **Confirm** on the car's screen.
5. On the watch press **START** again. ✅ *Your watch is now a key for this car.*
   It goes back to the home screen by itself.

The car lists the watch as an "Unknown" key (Controls → Locks). That's normal.

## Using it

| Screen | Button | Touch | What happens |
|---|---|---|---|
| Home, car locked | **Hold START** (~1 s) | Press and hold | Unlock (needs the watch on your wrist) |
| Home, car unlocked or unknown | Press **START** | Tap | Lock |
| Home | **UP** | Swipe down | Read the car's lock state again |
| Home | **DOWN** | Swipe up | Bluetooth key menu: Lock, Unlock, Check, Safety tips, Remove |

Opening the app reads the car's lock state over Bluetooth (read-only: it never wakes or unlocks
the car). After a lock or unlock the app closes itself. Settings (Garmin Connect): **Allow unlock**
(on), **Hold to unlock** (on), **Unlock only on wrist** (on).

**Remove the key:** in the car, *Controls → Locks* → delete the "Unknown" key. On the watch,
*DOWN → Remove from watch*. A changed VIN in the settings means a different car: the watch asks
to set up again. Clearing the VIN (e.g. you sold the car), or a VIN that can't be one, stops the
watch acting as any car's key until a valid VIN is entered. If setup fails at the final check,
the watch suggests checking the VIN: it's part of the car's signed answer.

> ⚠️ **Never leave your phone in the car.** A Tesla phone key inside the car can let anyone open it.

## Safety: same rules as the Bluetooth key in Tesla Remote

Everything in [SECURITY.md](../SECURITY.md) T16 applies: the key is made on the watch and never
leaves it; adding it needs the key card tapped inside the car and Confirm on its screen; each
command is signed, counted and expires within seconds; after setup the watch only talks to the
car whose key it saw during setup. Differences:

- No server: Bluetooth locks/unlocks are **not** reported or emailed anywhere. The public app has
  no debug log, scan test or lock history: it keeps only its key, the car's key and the lock state. The kill switch is deleting the key in the car.
- Unlock can be turned off in the settings (*Allow unlock*); there's no server switch.
- The VIN is not a secret (it's printed on the car); Garmin Connect stores it with the settings.

## For you: build and publish

```bash
make -C tesla-remote/watch key           # build (strict types), also run by make check
make -C tesla-remote/watch sim-key       # try it in the simulator (pretend car, test VIN preset)
make -C tesla-remote/watch test          # unit tests of both apps (key edition: test-key/)
make -C tesla-remote/watch key-release   # → tesla-remote/watch/bin/WatchKey.iq for the store
```

Publishing is a **public** app, so it goes through Garmin's review (usually a few days):

1. Connect IQ developer dashboard → **Upload an App** → `bin/WatchKey.iq` → version `1.0.0`.
2. Listing: title *Watch Key for Tesla*, category *Tools*, cover + 3 screenshots (simulator
   captures from `make sim-key`), the description below, a support email (not your personal one),
   and a privacy policy link: the app collects nothing, so a one-line page is enough.
3. Do it only after the owner says yes; every later upload is again reviewed.

Notes: "for Tesla" describes what it works with; the icon has no Tesla logo. Garmin may still ask
for changes. Which watches are listed: `manifest-key.xml`; how a watch gets added (simulator sweep,
memory, screens): [DEVELOPING.md](../../docs/DEVELOPING.md#5-add-a-watch-to-watch-key-for-tesla).

## Store listing text

Paste as is (Garmin rejects `<` and `>`).

**Title:** Watch Key for Tesla

**Description:**

```text
Turn your Garmin watch into a Bluetooth key for your own Tesla: lock and unlock standing next to the car, without your phone.

Set up once, sitting in the car with your key card or key fob:
1. In the Garmin Connect app, open this app's Settings and enter your car's VIN (on the windscreen or in the Tesla app).
2. Open the app on the watch: press START (Set up key), then START.
3. Tap the key card or key fob on the console, confirm on the car's screen, then press START.

Every day: press START to lock, hold START to unlock. Opening the app shows whether the car is locked (read over Bluetooth, read-only).

Safety:
- No account, no server, no internet. The watch talks only to your car, with Tesla's own signed key protocol, and its key never leaves the watch.
- Unlock needs a hold and the watch on your wrist. You can switch unlock off in the settings.
- Remove it any time: delete the key in the car (Controls, then Locks), then Remove from watch.
- Never leave your phone in the car.

Cars: Model 3, Model Y, Model S and X from 2021, and Cybertruck (tested on Model 3). Model S and X made before 2021 are not supported.

Works on 113 Garmin watches with Bluetooth for apps: Forerunner, fenix, epix, Venu, vivoactive, Instinct 3 and E, Enduro, MARQ, Descent, D2, Approach (see Compatible Devices).

Not made by or affiliated with Tesla, Inc.
```

**What's New** (for the version that adds watches):

```text
Now works on 113 Garmin watches (Forerunner, fenix, epix, Venu, vivoactive, Instinct 3 and E, MARQ, Enduro, Descent, Approach, D2), with screens laid out for each, including black-and-white ones. Setup now mentions the key fob too.
```
