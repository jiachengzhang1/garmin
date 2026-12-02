# Changelog

Version numbers follow MAJOR.MINOR.PATCH.

## 0.9.0 — 2026-12-01 (watch only)
- Same screen work as Watch Key 1.1.0 (shared code): text never cut to nothing, two-line error
  titles, safety tips fit, icons scale. Still only the Forerunner 970 for this app.
- Setup says **key card or key fob**. Store cover now uses the app icon (red car).

## Key edition 1.1.0 — 2026-12-01 (submitted to Garmin for review)
- **113 Garmin watches** instead of the Forerunner 970 only (Connect IQ 3.1+ with Bluetooth for
  apps): every one built, unit-tested and run through set up → check → read → lock → unlock
  against the pretend car under its own memory limit (`make test-devices`, new; the simulator has
  no real Bluetooth). Left out: watches whose Connect IQ has no Bluetooth module (fēnix 5/5S/5X,
  Chronos, FR645/935, Venu Sq/Sq 2 non-Music, Descent Mk1, D2 Delta; an independent review caught
  these, the sweep now checks), the 96 KB Instinct 2 family and Descent G1 (out of memory), and
  vívoactive 3 (no elliptic-curve crypto).
- **Screens for every shape:** colours map to white on black-and-white watches, layouts move
  below the Instinct's sub-screen, a compact layout for screens up to 280 px, text never cut to
  nothing, icons scale (`Screen` helper). Checked on Instinct E, Forerunner 55, Venu Sq, Venu X1,
  Venu 2S, fēnix 6 and Forerunner 970 with the simulator autopilot's screen gallery.
- **No debug features in the public app:** no Debug log or Scan test in its menu, nothing printed,
  no debug log and no lock history kept (`Edition.DEBUG`, `Edition.PHONE`). Tesla Remote keeps them.
- Small screens show "Watch asks? Choose Continue" while finding the car again (review fix).
- Setup says **key card or key fob** (Model S/X and Cybertruck owners often use the fob).
- The pretend car now answers in its own step, like a real car, so the simulator measures only
  the watch's work (older watches' watchdog tripped on both together).

## Key edition 1.0.0 — 2026-12-01 (new app, not uploaded yet)
**Watch Key for Tesla**, a shareable app built from the same code: only the Bluetooth key, for
the wearer's own car. No server, no Tesla account, no internet permission (`manifest-key.xml`,
own app id). VIN from the app settings; *Set up key* on the home screen walks through adding it
with the key card; then Lock / hold to Unlock as in Tesla Remote. Unlock can be switched off in
the settings. Guide: [docs/KEY-EDITION.md](docs/KEY-EDITION.md); SECURITY T18.
- Code split: shared `source/`, Tesla Remote only `source-phone/`, key edition only
  `source-key/`; builds `monkey.jungle` / `key.jungle` (+ `sim-key.jungle`). Tesla Remote behaves
  as in 0.8.0. `make check` also builds the key edition, and `make test` runs its own tests.
- Independent security review: nothing serious. Fixed: a cleared or mistyped VIN now stops the
  key (it used to keep working for the old car); a new VIN clears the old car's pinned key and
  lock state; "Unlock is off" label; VIN hint when setup's check fails; signing and server code
  are no longer in the key build.

## 0.8.0 — 2026-12-01 (watch + server)
After the first working Bluetooth key at the car:
- **Debug log goes to your server, no photos.** When the phone is connected, the watch sends
  new Bluetooth debug lines by itself (after each try, when home loads, when you open the log).
  Read them with `make watch-log`. Server: new signed route `POST /v1/debug` (log only, never
  acts or emails; 1.8 KB, 30/hour, printable text only; tested, and in `make security`), event
  `watch_debug`, saved query *6-watch-debug-log*. Needs a deploy (new API Gateway route).
- **Lock/Unlock on the home screen pick the way themselves.** With the Bluetooth key set up, the
  watch reads the car's lock state over Bluetooth on open, **also with the phone connected**. If the
  car answers (it's near), or there's no phone, the button goes straight over Bluetooth.
  Otherwise it goes through the phone, and **switches to Bluetooth by itself** when the phone way
  can't reach the car (no internet, phone silent for 12 s, server down, car didn't wake). If
  Bluetooth finds no car before sending anything, it switches to the phone. One switch at most;
  server refusals (revoked, not allowed, too many, expired) are never bypassed. Unlock is stricter:
  it switches only if the server can't still run it, and within 45 s of the press. With the phone
  there, a Bluetooth unlock is reported (emailed) before the app closes. No more digging into the
  Bluetooth key menu.
- **Always says which way.** Home's top line reads **via phone** or **via Bluetooth** (with its
  icon, also on the button); the progress screen shows it under the title and updates if the watch
  switches ways.
- **New app icon:** a Tesla-style car seen from the front (no grille, slim swept headlights,
  glass roof), white on a Tesla-red disc, like the 970's own icons (no Tesla logo: it's their
  trademark). Source: `watch/tools/launcher_icon.swift`.
- **No more stale lock state.** A lock/unlock the car confirmed (either way) now beats an
  **older** copy from Tesla's servers, which used to overwrite it on the next refresh; a fresh
  Bluetooth read stays on screen for its minute. A newer server copy still wins. Home also
  refreshes when you come back to it after a minute.
- Second independent review fixes: a command waiting behind another phone request is dropped on
  BACK or a switch, and never sent after waiting 10 s (it would have been signed as fresh, so an
  unlock could land long after BACK; older builds had this too); a press always goes the way the
  screen shows; a Bluetooth read never overrides newer data; Lock stays behind a pending phone
  unlock; debug uploads are plain ASCII and stop after a refused signature (no alert storm); a
  quick hold right after opening the app works again.
- Independent review fixes: a START press on "All set" could reach home as a Lock press (now
  ignored); a slow phone unlock could still run on the server after switching to Bluetooth (unlock
  now switches only when that's impossible); automatic Bluetooth reads pause after a failure and
  stop after a declined prompt, across app opens.
- **Setup ends on the home screen.** After "All set" (or *Check*, or *Remove key*) the watch goes
  back to home by itself after 4 s (or on START/BACK) and says "Bluetooth key ready". Before, BACK
  landed on menus built before setup that still said *Set up*.

## 0.7.5 — 2026-12-01 (watch only)
First real-car run: setup added the key ✅ (the car lists it as "Unknown": the watch is none of
Tesla's key types). The check then timed out **while the car's signed answer was arriving**:
- On the watch, the car's Bluetooth chunks (20 bytes) come about **1 s apart**, and Connect IQ
  has no way to ask for a faster link. A signed handshake reply is 177 bytes, so ~9 s; the watch
  gave up after 8 s. Now it waits 12 s, then keeps waiting 2 s at a time while its own message is
  still going out or a reply addressed to it is still arriving (the car's chatter doesn't count).
  A stalled reply (3 s with nothing new), or 40 s in all, ends the wait.
- **Commands would have expired early.** The watch set its copy of the car's clock when the
  handshake reply *finished* arriving (~9 s after the car read its clock), so a command's 15 s
  lifetime was really ~6 s, close to how long sending it takes. Now it counts from the reply's
  first chunk, capped at 10 s: that first chunk isn't signed, so a relay could fake an early one;
  with the cap a held command stays valid at most 25 s (SECURITY T16). An independent review
  found this and the chatter problem; both fixed and tested.
- Debug log: `tx done in N s` (how long sending took) and `car clock from first chunk`.
- The 31-byte messages the car also sends (field 3 only) are a retired format Tesla's own library
  ignores too; the log keeps calling them "not for us".

## 0.7.4 — 2026-12-01 (server only)
- **Clearer alert emails.** Each one now says whether something was **blocked** or **happened**:
  "BLOCKED: wrong pairing codes tried" (nothing was paired) vs "NEW WATCH ADDED: <name>" (it can
  control the car; how to remove it). The AWS alarm texts start with "BLOCKED, nothing ran".
- `make security` marks its pairing codes as test codes, so its emails say "security test: …"
  instead of looking like a real attack or a real new watch. The mark changes wording only.
- `attacktest`: throttle timing can no longer hide the revoke check. The pairing flood now
  **fails** the run if any request isn't refused, and only **warns** if AWS's edge throttle
  didn't trigger (AWS applies it approximately; SECURITY T4 corrected).
- protobuf 1.36.12 (Dependabot).

## 0.7.3 — 2026-12-01 (watch only)
Two independent reviews (connection flow; protocol against Tesla's Go library v0.4.1). Fixed:
- **A signed refusal showed "Done".** The car can answer a lock/unlock it authenticated but won't
  do (a door open, not in Park, …) with `nominalError`; the watch ignored it, showed ✅ and the
  server emailed "unlocked". Now: "Car refused: a door or trunk is open" etc. A signed
  `commandStatus OK` is "accepted", and the final reply (as Tesla's `executeRKEAction`) is "done".
- **Busy car = failure.** A waking car answers "busy" (fault 1 / WAIT). The watch now sends a
  fresh signed command after 1 s (up to 4 times within 15 s). A busy handshake no longer makes it
  skip your own car as "not ours".
- Unsigned faults no longer end a command as failed: they prove nothing, so the watch waits for
  the signed answer ("Not confirmed" if none comes).
- A trusted "key not on the car" from your pinned car is reported, instead of trying a
  neighbour's Tesla next.
- Late Bluetooth callbacks from an earlier attempt (a leftover connection, BACK, a timeout) no
  longer break the next one; a late connect after a cancel is hung up.
- Crash fixes: oversized protobuf lengths, truncated fixed64, short GCM nonce/tag, an invalid car
  key point, exceptions from Bluetooth writes and profile registration.
- "Remove from watch" also drops the key from memory; a VIN change ends a running action with a
  result instead of a spinner forever.
- Home doesn't re-read the car on every return after a failure (1 min pause), or at all after you
  decline the watch's Bluetooth prompt (it would just ask again).
- "Car found, but no answer" instead of "Car not found" when the car was found but the watch's
  prompt stayed open. Scan test resumes after a notification. Old Bluetooth reports (> 14 days)
  are still sent instead of refused and dropped.
- Tests: 4 new reply vectors from Tesla's library (final, refusal, busy signed/unsigned), hostile
  input, old reports (27 tests).

## 0.7.2 — 2026-12-01 (watch only)
Second car test, read from the new debug log: the watch **found the car** (beacon at -44 dBm) and
started connecting, then cancelled itself.
- **Fixed:** the watch's own prompt *"Unknown BLE will use an open connection. Continue"* covers
  the setup screen, and the setup screen cancelled whenever it was covered. It also ignored results
  after that cancel, so it showed "Finding car…" forever. Only BACK cancels now.
- Setup (car not learned yet) only accepts a car with a strong signal (better than -70 dBm; in the
  car it's about -45), never a neighbour's Tesla at -85 to -95.
- Choosing anything but *Continue* on that prompt now says so ("Not allowed. Choose Continue when
  the watch asks.") instead of a generic Bluetooth error. The finding screen says "Watch asks?
  Choose Continue".
- Finding + connecting may take up to 35 s (was 20 s), to leave time for the prompt.
- Devices left paired by an earlier attempt are dropped before each scan. In the log a cancelled
  attempt held a connection slot (5 → 4) and hid the car from every later scan.
- **Neighbour's Tesla:** the lock-state read on the home screen now does the signed handshake first,
  so it only shows a state from **your** car (it used to read whichever Tesla answered). A car that
  doesn't answer the handshake is skipped for the next one, like a car with the wrong key.

## 0.7.1 — 2026-12-01 (watch only)
First try at the real car: **"Car not found"**. Garmin watches scan passively and never see the
Bluetooth "scan response", which is where a Tesla puts its name (its main packet is full with a
beacon). So the watch never matched the name.
- The watch now also reads the name from the raw advertisement, and otherwise picks the **strongest
  Tesla beacon**. If the handshake shows it's another car (`wrong_car`, not paired, bad signature),
  it moves on to the next beacon it heard (up to 4). The car-key check still refuses every car but
  yours, so this doesn't loosen security.
- New **Bluetooth key → Debug log**: every Bluetooth step (scan, car picked, connect, subscribe,
  sizes and field numbers of messages, handshake/reply check results, final code) with timings,
  kept for the last 150 lines. No keys, VIN or message contents.
- New **Bluetooth key → Scan test**: 10 s of listening that shows devices seen, Tesla beacons with
  signal strength, and whether your car's name is readable. It never connects or sends anything.

## 0.7.0 — 2026-12-01 (server deployed; security review passed; **unlock switched on**)
Security review fixes (see SECURITY.md → Review results):
- **Bluetooth: only the car's signed reply counts as "Done".** A relay between watch and car could
  otherwise fake "Locked ✓" while the car stayed unlocked. Unsigned replies now mean "failed" or
  "Not confirmed by car · Check the car before you leave."; a busy (WAIT) reply isn't "Done" either.
- Car key pinned only by the setup/check step (in the car); lock/unlock refused without it; a
  different car key is refused before any key math; an unsigned "not paired" no longer resets setup.
- A lock/unlock sent but never confirmed is reported (`st=sent`) and emailed ("check the car").
- A press queued behind a failed Bluetooth state read is dropped instead of firing late; a press
  never does the opposite of what the button showed; Bluetooth state labelled "unverified".
- `admin check-keypage`: run right before approving a key in the Tesla app.

## 0.6.2 — 2026-11-30 (deployed)
- **First deploy** to AWS (us-east-2): `https://car.<domain>` is live with an Amazon
  certificate; the public key page serves only the public key; unlock is still off.
- Fixed: `make -C server build` kept stale Lambda bundles (fixed file dates made `zip -FS` skip the
  update), so a deploy could ship old code. The bundle is now rebuilt every time (still byte-identical
  for the same code).

## 0.6.1 — 2026-11-30 (not yet deployed)
- No phone and no Bluetooth key: the line above the button says "Bluetooth key not set up", and
  pressing the grey button opens *Bluetooth key → Set up*.
- **Pretend car for the simulator** (`watch/source-sim/`, never in the watch build): speaks the real
  protocol, so setup, lock-state read, lock/unlock, auto-close and the report can be reviewed.
  Two new end-to-end tests run the watch's protocol code against it.
- **Security fix:** the watch saves your car's public key at setup and refuses any other car's
  handshake ("Not your car"). Before, a look-alike car could sign its own handshake and show "Done".
- Fixed a "Too Many Timers" crash: all delays now share one system timer (`Later.mc`, tested).
- Unit tests now build with the simulator build (so they include the pretend car).

## 0.6.0 — 2026-11-30 (not yet deployed)
- **Clear "no phone" signs everywhere.** Bottom line ⌀ "No phone"; the line above shows how old the
  data is; phone-only features say "Needs phone" in the list and explain why when chosen; UP says
  "Refresh needs phone"; the home screen notices the phone leaving/returning within 3 s ("Phone connected"
  + fresh status).
- **Friendlier errors:** every failure shows the problem plus what to do ("Phone didn't answer ·
  Open Garmin Connect on the phone."), with a phone icon when the phone link is the cause. Losing
  the phone mid-command says "Phone lost. Still trying…".
- **Bluetooth, phone away:** reads the real lock state from the car when the app opens (read-only,
  doesn't wake it), keeps the link 30 s so a press acts at once, and closes the app after ✅.
  Lock/Unlock · Bluetooth at the top of the list.
- **Bluetooth actions are reported** to the server when the phone is back (new signed route
  `POST /v1/events`, log event `ble_action`, email for unlocks). Tested: signed only, allow-list,
  time limits, a changed body is refused, never makes the car act.
- Warning: never leave your phone in the car (setup screen, *Safety tips*, docs). Hot-key tip.
- Infra: one new API Gateway route (needs `make deploy`).

## 0.5.0 — 2026-11-30 (not yet deployed)
- **Phone-free lock/unlock over Bluetooth** ([docs/BLE.md](docs/BLE.md)). The watch becomes its own
  Tesla key (added once in the car with the key card) and talks to the car directly when the phone
  isn't connected. Everything else still goes through the phone.
- Tesla's vehicle-command protocol on the watch: P-256 key, ECDH session, AES-GCM (built on AES),
  signed and counted commands with a 15 s expiry, verified car replies. 12 new watch tests check it
  byte for byte against Tesla's Go library (`server/cmd/blevectors`) and Tesla's spec examples.
- New *Bluetooth key* menu: set up, check, lock, unlock (hold to confirm), remove.
- Server: `/v1/status` now includes the VIN (signed, paired watches only; tested) so the watch can
  find the car over Bluetooth.
- Not yet tried on the real car.

## 0.4.2 — 2026-11-30 (not yet deployed)
- Second simulator review (failures, charge port, pickers, phone away, off-wrist, re-pair).
- Fixed: re-pairing with a new code was impossible once paired; must-act errors (re-pair,
  clock, https, server URL) now stay on screen; all errors shortened to fit the round screen;
  without a phone the action button greys out ("Phone offline") and the screen recovers by
  itself; charge limit / temperature / seat labels update after a change.
- Verified: refused commands flip their switch back; charge port needs a hold; "Waking car"
  shows; off-wrist unlock is refused and nothing is sent.
- Local server: `-fail cmd1,cmd2` makes the pretend car refuse commands (testing only).

## 0.4.1 — 2026-11-30 (not yet deployed)
- Controls hardened and tested with the physical buttons in the simulator: a START release
  after a hold no longer closes the progress screen; no stuck hold ring; screen taps are never
  swallowed; key auto-repeat can't restart a hold; a hold only unlocks if the car is still
  locked; double presses send one command; menu switches flip back if the command fails;
  one request can wait for another; home refreshes after an early BACK.
- README: controls table.

## 0.4.0 — 2026-11-30 (not yet deployed)
- Watch app compiles under strict type checking (SDK 9.3.0, Forerunner 970); unit tests pass
  in the simulator, including the shared signing test vector.
- Reviewed in the simulator end to end (pairing, status, actions, climate preset, unlock by
  hold, lock by tap). Fixes: pairing code kept after network errors; clear HTTPS-required
  message; unknown errors show their code; layout spacing; shorter labels; hints auto-clear;
  65x65 launcher icon; glyphs the watch font lacks removed.
- `make -C watch sim` (preset simulator build) + `make -C server local` (pairing code 123456).

## 0.3.2 — 2026-11-30 (not yet deployed)
- DNS stays fully at Cloudflare (no Route 53 zone): Terraform prints 2 CNAME records to add
  by hand (`make dns` → certificate record, `make deploy` → car record). AWS cost ~$1.45/mo.

## 0.3.1 — 2026-11-30 (not yet deployed)
- Domain is registered at Cloudflare; Terraform creates a Route 53 zone only for
  `car.<domain>` and prints the 4 NS records to add in Cloudflare (`make dns`,
  `make dns-check`). Variable `zone_name` is now `domain`.

## 0.3.0 — 2026-11-30 (not yet deployed)
- Moved to the AWS project "Garmin Apps" (new AWS experience): everything in **us-east-2**.
- The Tesla public key is now served by the API at `https://car.<domain>/.well-known/…`
  (validated at startup: P-256 public key only). Removed CloudFront, its S3 bucket and the
  us-east-1 certificate. One domain for the watch and for Tesla.
- Single-Region CloudTrail; removed the IAM Access Analyzer analyzer (not on the Free plan).
- `scripts/with-aws.sh` lets Terraform and the Go tools use `aws login` sessions;
  `make admin ARGS=…` runs the admin tool with the server's settings.

## 0.2.0 — 2026-11-30 (not yet deployed)
- Security review fixes: job age limits, run-once job claim, token refresh lease, per-purpose KMS
  permissions, worker table limits, quieter/more precise alarms, safer revoke and login, HTTPS-only
  server URL, wrist check on by default, safety settings removed from the on-watch menu.
- Logs: CloudWatch dashboard, saved Logs Insights queries, `make logs / logs-errors / audit`.
- Costs: status asks Tesla at most once a minute; global 40 commands/hour cap; secret cache.
- Repo: moved into the `garmin` monorepo; account-wide AWS in `platform/aws`; one pipeline
  (`scripts/check.sh`) shared by local runs and GitHub Actions.

## 0.1.0 — 2026-11-30 (not yet deployed)
- Server: signed-request API (pairing, status, commands, jobs), background worker using Tesla's
  `vehicle-command` library, KMS-sealed device secrets and Tesla tokens, allow-list + rate limits,
  unlock/pairing alerts, weekly token refresh, `admin` tool, `attacktest` tool.
- Infra: Terraform for API Gateway, two Lambdas, DynamoDB, KMS, Secrets Manager, S3+CloudFront public key,
  SNS alerts + CloudWatch alarms, budget, CloudTrail.
- Watch: home screen (battery ring, lock state, contextual Lock/Unlock with hold-to-confirm), glance,
  climate (presets, temperature, seat/wheel heat, defrost), charging (port, start/stop, limit), Sentry,
  progress with haptics, plain-language errors, feature switches, pairing.
- Unlock is OFF on the server until the security review passes.
