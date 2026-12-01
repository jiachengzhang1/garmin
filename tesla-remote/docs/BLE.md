# Phone-free lock/unlock (Bluetooth key)

**What it's for:** you go for a run, leave the phone in the car (or at home), and still lock and unlock the car from the watch.

**How:** the watch becomes a Tesla key of its own. It talks to the car **directly over Bluetooth**, with no phone, no internet and no server. Everything else (climate, charging, Sentry, status) still goes through the phone and your server as before.

```
 Phone nearby:   Watch ──▶ Phone ──▶ Your server ──▶ Tesla ──▶ Car     (all features)
 No phone:       Watch ──Bluetooth (a few metres)──────────────▶ Car     (lock / unlock only)
```

You don't pick the path: the home button does.

| Situation | Lock / Unlock goes |
|---|---|
| No phone | Bluetooth |
| Phone connected, and the car just answered the watch over Bluetooth (it's near) | Bluetooth (no internet, no waking the car) |
| Phone connected, car not heard over Bluetooth | Phone → server |
| **Lock**: the phone way didn't work (no internet, phone silent 12 s, server down, car didn't wake, …) | **switches to Bluetooth by itself**; the screen says `Phone can't reach car. Trying Bluetooth…` |
| **Unlock**: the request certainly never left the watch (no phone link, still waiting behind another request), or the server's attempt ended without confirming it (car didn't wake, …), within 45 s of your press | switches to Bluetooth the same way |
| Bluetooth found no car before sending anything (lock; unlock within 45 s) | switches to the phone (`Car not near. Trying phone…`) |

You can always see which way it goes, and a press always goes the way shown: the home screen's top line says **via phone** (phone icon) or **via Bluetooth** (Bluetooth icon, blue), and the big button carries the same icon. The progress screen says it too, under the title, and changes if the watch switches. It switches **once** at most, and never does the opposite of what you asked (lock and unlock are safe to repeat). Unlock is stricter on purpose: if the phone request **might** still reach your server (a timeout, a slow phone), the watch does not also unlock over Bluetooth, so there's never an unlock the watch says failed, or one long after you gave up waiting. Your server's **refusals are never bypassed**: a revoked watch, a feature switched off, a too-old request or a rate limit shows the error instead. It doesn't switch after you said no to the watch's Bluetooth prompt or pressed BACK. The unlock checks (allowed, on your wrist, hold) are done once, before either way. With the phone there, a Bluetooth unlock is reported to your server (and emailed) before the app closes. Right after a phone unlock (2 min, unless the server confirmed it), Lock goes through the phone too, so your server keeps the two in order.

> ⚠️ **Never leave your phone in the car.** If it's a Tesla phone key, the car can open for anyone who pulls the handle while it's inside. The watch reminds you at the end of setup and under *Bluetooth key → Safety tips*.

**The watch never unlocks by itself.** It is not a "walk up and it opens" key: it only connects when the app is open, and only locks/unlocks when you press.

---

## Set it up (once, about 2 minutes, in the car)

| Step | You do | The watch shows |
|---|---|---|
| 0 | Open the app once with the phone nearby. The watch learns the car's VIN from your server. | (normal home screen) |
| 1 | Sit in the car with your **key card**. On the watch: **DOWN → Bluetooth key → Set up → START**. If the watch asks *"Unknown BLE will use an open connection"*, choose **Continue**. | `Finding car…` |
| 2 | Tap the **key card** on the console (behind the cup holders), then tap **Confirm** on the car screen. Press **START** on the watch. | `Tap key card on the console…` |
| 3 | Wait for the check mark. | `Lock/unlock now works without phone.` ✅ |

Then, strongly recommended: **turn on PIN to Drive** (car: *Controls → Safety → PIN to Drive*). See "Why PIN to Drive" below.

**Check it any time:** *Bluetooth key → Check key* (near the car).

## Use it

**Tip: open the app with one press.** On the watch: *Settings → System → Hot Keys* → pick a button hold → **Tesla Remote**. Then it's: hold that button, then hold START.

What happens when you open the app (with the Bluetooth key set up):
1. The watch asks the car over Bluetooth "locked or not?" (read only; it never wakes the car or unlocks). Without the phone, the line above the button shows `Checking car over BT…`, then `Lock state from car (BT)`. With the phone, the answer updates the lock state and stays on screen while it's fresh (1 min), even if a refresh brings Tesla's older copy. A lock/unlock the car **confirmed** (either way) is kept until a **newer** copy arrives from Tesla's servers (e.g. after you used the Tesla app). The automatic read pauses for a minute after it fails (car away) and stops after you say no to the watch's Bluetooth prompt, until a Bluetooth action you start works.
2. The big button now offers the right action, and the connection stays up for 30 s, so your press acts at once.
3. After ✅ and a buzz, the app **closes itself** (you're about to drive or run). ✅ only appears when the car's **signed** reply says it's done. If the reply is lost, you see **"Not confirmed by car · Check the car before you leave."**, and your server emails you once the phone is back.

| Situation | What to do |
|---|---|
| Phone not with you, car locked | On the home screen, **hold START** (or press and hold the screen) |
| Phone not with you, car unlocked | Press **START** |
| `Car not in BT range` | Walk closer; pressing the button tries again |
| You want the other action anyway | **DOWN**: the list starts with **Lock · Bluetooth** and **Unlock · Bluetooth** |
| Watch asks *"Unknown BLE will use an open connection"* | Choose **Continue**. It's the watch's standard question for a Bluetooth device without Garmin pairing; the Tesla protocol does its own encryption and signing. |
| `Not allowed. Choose Continue when the watch asks.` | You chose *Learn More* or BACK on that question: try again and choose **Continue** |
| `Car refused: a door or trunk is open` (or `not in Park`, `Car refused it`) | The car got the command, checked it, and **signed** that it won't do it. Fix the cause and press again. |
| `Car found, but no answer` | The car was found but never got ready, usually the watch's *Continue* prompt left open. Retry and choose **Continue**. |
| Debug log: `line busy, waiting (n)` | Normal: on the watch the car's answer comes in 20-byte pieces about 1 s apart. The watch waits while its own message is still going out or the reply to it is still coming in (up to 40 s per answer). The car's other chatter doesn't count. |
| `Busy, try again` | The car kept answering "busy" (waking up) for 15 s. Press again. |
| `Car not found. Get closer.` | Walk to within a few metres; Bluetooth range is short. Still not found? Run *Bluetooth key → Scan test* next to the car (below) |
| `Key not on the car` | The key was removed from the car: repeat setup |
| `Not your car` | A different car answered (or your car's key module was replaced): if it's really your car, repeat setup in the car |
| Grey `Needs phone`, "Bluetooth key not set up" | No phone and no key yet: press the button to open *Bluetooth key → Set up* |

**Scan test** (*Bluetooth key → Scan test*) listens for 10 s and shows what the watch hears. It never connects or sends anything.

| Line | Next to your car you want |
|---|---|
| Devices seen | More than 0. If 0, the watch's Bluetooth scan isn't working: restart the watch |
| Tesla beacons | 1 or more (your car), around −50 to −80 dBm. If 0 while other devices show, the watch can't hear the car |
| Your car's name | Often "not seen": Garmin watches don't read the part of the signal that holds the name. That's fine; the watch then uses the Tesla beacon |
| Other Tesla names | Other Teslas nearby that the watch could identify (never used) |

**Debug log** (*Bluetooth key → Debug log*) lists the steps of the last tries (up to 150 lines, kept across app restarts). Each try starts with a yellow `== action time` line. The other lines show seconds since that start and one step: the scan (adverts heard, Tesla beacons with signal strength, whether your car's name was seen), which car was picked, connecting, subscribing, each message sent and received (size and protobuf field numbers only), the handshake and reply checks, and the final result. UP/DOWN scrolls, START clears it. It never records keys, the VIN or message contents.

**No photos needed:** whenever the phone is connected, the watch sends the new lines to your server by itself (after each Bluetooth try, when the home screen loads, and when you open the Debug log). The bottom line of the Debug log says `sent` or `N to send`. On your computer:

```bash
make -C tesla-remote watch-log            # last 24 h
make -C tesla-remote watch-log SINCE=2h
```

It waits for the phone app to be idle, so a Lock press waits behind at most one small upload; and a press that had to wait more than 10 s is never sent late: it switches to Bluetooth (or fails) instead. Lines the phone couldn't send yet stay on the watch until next time.

Hold-to-unlock and *Unlock only on wrist* apply here too, and so does the server's `unlock` switch (the watch remembers it from the last status).

## Remove it

1. **Watch:** *Bluetooth key → Remove from watch*. This deletes the watch's private key.
2. **Car:** *Controls → Locks* → find the extra phone key → delete. **Do this too**: the car keeps trusting the key until you delete it there.

Lost watch? Do **step 2** at once (the car screen, or with the Tesla app if it lists keys). That alone is enough.

---

## Try it in the simulator (pretend car)

The simulator build has a **pretend car** for the Bluetooth key, so every screen can be reviewed without a Tesla. It speaks the real protocol: it signs its handshake, checks each command (replays and tampering are refused) and encrypts its replies. The key card tap is pretended.

1. Terminal 1: `make -C tesla-remote local`. Terminal 2: `make -C tesla-remote/watch sim`.
2. With the phone "connected" (simulator *Settings → Connection Type → BLE → Connected*), open the app once (it learns the VIN).
3. *Connection Type → BLE → Not Connected* → press the grey button → *Set up* → START → START → ✅ → back to home by itself, with "Bluetooth key ready".
4. Home shows `Lock state from car (BT)`, **via Bluetooth** at the top, and the Bluetooth icon on `Hold to unlock`. DOWN → *Lock · Bluetooth* → ✅ → the app closes.
5. With the phone connected, home also says **via Bluetooth** (the pretend car is always near). To see the phone→Bluetooth switch, stop the local server and press Lock before the Bluetooth read finishes.
6. Back to *Connected* and reopen: the server log shows `ble_action` (the report).

The pretend car lives in `watch/source-sim/`, which only `sim.jungle` includes. The watch build (`monkey.jungle`) uses `source-real/` instead, so a real watch can never talk to a pretend car.

## How it works (for the curious)

- **The key.** On first setup the watch makes a P-256 key pair. The private half stays in the app's storage on the watch and never leaves it. The car is told the public half.
- **Adding it.** Exactly like adding a new phone key: the watch sends "please add this key", and the car only accepts it after the **key card tap and the on-screen Confirm**. Nobody can add a key from outside the car.
- **Each command.**
  1. The watch finds the car. Every Tesla sends a Bluetooth beacon (the same for all Teslas) and its name (`S` + part of a hash of the VIN + `C`). Garmin watches scan passively and usually can't read the name, because Tesla puts it in the "scan response". So the watch uses your car's name if it can read it. Otherwise it listens for 1.5 s and tries the strongest Tesla beacon. If the handshake shows that car isn't yours (different car key, doesn't know this watch, or doesn't answer), it tries the next one (up to 4). Setup, before your car's key is known, only accepts a car with a strong signal (better than -60 dBm; about -45 inside the car), so a neighbour's Tesla is never picked there. The home screen's lock-state read also does the handshake first, so it only shows your car's state. The car-key check in step 2 is what makes this safe: only your car, checked at setup, gets a command.
  2. It does a handshake: an ECDH key agreement, and the watch checks the car's signed reply.
  3. It sends one AES-GCM encrypted, signed lock or unlock with a counter and a 15-second expiry, so a recorded message can't be replayed later (at most 25 s if someone relays the car's reply; see SECURITY T16).
  4. It checks the car's encrypted reply.
- **Same protocol as Tesla's own tools.** It is a byte-for-byte copy of [Tesla's vehicle-command](https://github.com/teslamotors/vehicle-command) protocol. The watch tests (`watch/test/BleTest.mc`) check every message against bytes from Tesla's own Go library (`server/cmd/blevectors`) and the examples in Tesla's protocol spec.
- **Code.** `watch/source/ble/`:
  - `TeslaBle` (Bluetooth link) and `TeslaAdv` (reading advertisements)
  - `Framer` (message chunks)
  - `TeslaProto` and `Pb` (messages)
  - `Gcm` and `TeslaKey` (crypto)
  - `BleKey` (one lock, unlock or setup)
  - `BleUi` (screens)

## Why PIN to Drive

Tesla has no "unlock-only" key role. The watch's key is a normal **driver** key, the same as a phone key. The watch app itself can only lock and unlock. But anyone who copied the private key out of the watch could, with special software, use it like a phone key, which includes driving. **PIN to Drive** closes that: the car won't drive without your 4-digit PIN, whatever key is used.

## Security notes

| Risk | Defense |
|---|---|
| Someone nearby replays or changes a recorded Bluetooth message | Every command is encrypted and signed with a fresh session key and counter, and expires in 15 s (25 s at most if a relay is in the middle). The car rejects replays. |
| A fake "car" answers the watch | At setup (in the car, after the key card tap) the watch saves **your car's public key**. Afterwards, a handshake signed by any other key is refused (`Not your car`) before any command is sent. (A look-alike can sign a handshake with *its own* key, which is why the key is saved, not just the signature checked.) |
| Someone adds their own key to the car through this app | Adding any key needs the physical key card tap **inside** the car and Confirm on the screen. |
| The watch is lost or stolen | The finder must be within Bluetooth range of the car and pass the hold (and wrist) check. **Delete the key in the car** (*Controls → Locks*) as soon as you notice. PIN to Drive stops driving away. |
| The private key is copied off the watch (e.g. from the app's storage) | Garmin offers apps no secure key storage. Mitigations: PIN to Drive; remove the key in the car if the watch is lost or serviced. |
| Bluetooth unlocks happen without your server | The watch keeps a log of its last 20 Bluetooth locks/unlocks and sends it when the phone is back: you get the same `ble_action` log line and the "car unlocked" email, just later. The server only records these reports; it never acts on them. |
| A fake "car" shows the wrong lock state | The lock-state read is unsigned (as in Tesla's own tool), so it only changes what the screen **shows**. Lock and unlock themselves are always signed and checked. |
| The server leaks the VIN | Only signed requests from a paired watch receive it (tested). The VIN alone can't unlock anything. |
