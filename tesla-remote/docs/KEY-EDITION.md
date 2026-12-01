# Watch Key for Tesla (key edition, for friends)

A second app built from the same code as Tesla Remote, made to share. It turns a Forerunner 970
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

## For a friend: set it up once (5 minutes, in the car)

1. Install **Watch Key for Tesla** from the Connect IQ Store.
2. In the **Garmin Connect** app on the phone: the watch → Apps → Watch Key for Tesla →
   **Settings** → **Car VIN**. The VIN is on the windscreen (driver's side) or in the Tesla app.
   ✅ The watch now shows *Set up key*.
3. Sit in the car with the **key card**. On the watch press **START** (*Set up key*) → **START**.
   If the watch asks *"Unknown BLE will use an open connection"*, choose **Continue**.
4. **Tap the key card** on the console, then **Confirm** on the car's screen.
5. On the watch press **START** again. ✅ *Your watch is now a key for this car.*
   It goes back to the home screen by itself.

The car lists the watch as an "Unknown" key (Controls → Locks). That's normal.

## Using it

| Screen | Button | Touch | What happens |
|---|---|---|---|
| Home, car locked | **Hold START** (~1 s) | Press and hold | Unlock (needs the watch on your wrist) |
| Home, car unlocked or unknown | Press **START** | Tap | Lock |
| Home | **UP** | Swipe down | Read the car's lock state again |
| Home | **DOWN** | Swipe up | Bluetooth key menu: Lock, Unlock, Check, Safety tips, Scan test, Debug log, Remove |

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

- No server: Bluetooth locks/unlocks are **not** reported or emailed anywhere, and the debug log
  stays on the watch. The kill switch is deleting the key in the car.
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
for changes. Only the Forerunner 970 is listed for now (the app was only tested there).

Suggested store description:

> Use your Forerunner 970 as a Bluetooth key for your own Tesla: lock and unlock standing next to
> the car, without your phone. Set up once in the car with your key card. No account, no server,
> no internet: the watch talks only to your car, with Tesla's own signed key protocol. Hold to
> unlock, and only while you wear the watch. Not made by or affiliated with Tesla.
