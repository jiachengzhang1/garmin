# Security

**The one question:** *Could anyone other than me make the car do something?*

This file covers four things:
- the threats, and the defense against each
- the security review you must pass before turning on **unlock**
- the review results
- what to do if you think you've been hacked

---

## 🚨 If I think it's hacked

Do these in order. Each step works even if the earlier ones fail.

1. **Cut off every watch:**

   ```bash
   cd ~/Projects/garmin/tesla-remote && make admin ARGS=revoke-all
   ```

2. **Remove the keys from the car.** In the car: *Controls → Locks* → find the key named after `key.<your domain>` → delete. The server is then useless even if fully taken over. If the watch has a **Bluetooth key** ([docs/BLE.md](docs/BLE.md)), delete that phone key here too.
3. **Revoke the Tesla login.** Visit `https://auth.tesla.com/user/revoke/consent?revoke_client_id=<your Client ID>`, or use the Tesla app: *Security & Privacy → Third-Party Apps*.
4. **Lock down AWS** (in [AWS Settings](https://settings.aws.com/)):
   - change the sign-in password and MFA of the provider you sign in with (Google/GitHub/email)
   - delete any access keys you don't recognize (*IAM → Users*)
   - look at CloudTrail (*CloudTrail → Event history*) for actions you didn't do
5. Rotate the Tesla Client Secret on developer.tesla.com, then make a new car key and run setup steps 1, 3 and 4 again.

---

## Threats and defenses

| # | Threat | Defenses |
|---|---|---|
| T1 | **A stranger on the internet calls the server** | Every request must be signed with a 32-byte secret only your watch has (HMAC-SHA256). The signature is checked in constant time. Only 6 routes exist (5 for the watch, 1 public-key file for Tesla); everything else is a 404 at the AWS edge. The default AWS URL is switched off; HTTPS only, TLS 1.2+. |
| T2 | **Someone records a request and replays it** | Each request carries a one-time random number (nonce) that the server remembers, and a timestamp that must be within 60 s. A replay or an old request is refused. |
| T3 | **Someone changes a recorded request** (e.g. lock → unlock) | The signature covers the method, path, time, nonce, device and command. Any change breaks it. |
| T4 | **Someone guesses the pairing code** | The code is 6 digits and works **once**. It expires in 10 minutes and locks after 5 wrong tries. You get an email on lockout and on every new pairing. Extra: the edge throttle on the pairing route (1 request per 5 s) slows a flood, but AWS applies it only approximately (13 requests in ~1 s got through in a test), so the lockout is what's relied on. `make security` fails if any flood request isn't refused, and only warns if the throttle didn't trigger. |
| T5 | **The watch is lost or stolen** | `admin revoke <id>` cuts it off instantly. Unlock needs a ~1 s **hold**, and optionally "watch on wrist". You get an email on every unlock. |
| T6 | **The phone or its network is snooped** | HTTPS end to end. The secret crosses the network once (at pairing, over HTTPS) and is never sent again. Requests can't be replayed (T2). |
| T7 | **A paired watch (or its secret) is abused** | Allow-list: only the commands you switched on; no remote drive, no passthrough. 30 commands per hour. An alarm fires on any request for a disabled command. Every unlock and charge-port-open sends an email. |
| T8 | **The AWS account is broken into** | MFA, no root keys, and CloudTrail records every change. The worst case is still limited: removing the car key (*Locks* screen) ends all access. |
| T9 | **A secret leaks through Git, logs or Terraform** | Secrets live only in Secrets Manager or DynamoDB, encrypted with KMS. Terraform creates empty "boxes"; values go in via `admin`. Logs never print tokens or signatures. `.gitignore` blocks keys. Pre-commit and CI run `gitleaks`. |
| T10 | **A code library has a known hole** | `govulncheck` in CI; Dependabot opens weekly updates; versions are pinned (`go.sum`). Signing uses **Tesla's own library**, not homemade crypto. |
| T11 | **Too much power inside AWS** | Each Lambda has its own role. Only the worker can read the car key; the API can't. KMS use is limited to this app's encryption context. |
| T12 | **Surprise bill from a flood** | Edge throttling (about 2 req/s; AWS applies it approximately); decrypted device secrets cached ~10 min so floods don't each cost a KMS call, a Lambda run limit, and a budget email at $3. |
| T14 | **A command happens long after you asked** (e.g. unlock after you walked away) | Jobs must start within 30 s and reach the car within 90 s of the request, or they're cancelled ("Too slow to reach car. Nothing was done."). Duplicate background events can't run a command twice. |
| T15 | **Someone edits the app settings on your phone** to point at their own server | The watch only talks to `https://` servers. Hold-to-unlock and the wrist check can only be changed in Garmin Connect, not on the watch. |
| T16 | **The watch's Bluetooth key is abused** (phone-free lock/unlock, [docs/BLE.md](docs/BLE.md)) | Adding the key needs the key card tapped **inside** the car plus Confirm on the screen. Each command is encrypted, signed, counted and expires in 15 s (Tesla's own protocol, checked against Tesla's library in `watch/test/BleTest.mc`). On the watch's slow Bluetooth link (~1 s per 20-byte piece) the watch dates the car's clock from the first piece of the car's reply; that piece isn't signed, so an active relay could fake an early one. The shift is capped at 10 s, so even then a held command stays valid **at most 25 s** (accepted risk; without the shift, honest commands would expire ~9 s early). The watch verifies the car's signature before sending anything, and after setup only accepts **your car's** key (saved at setup in the car), so a look-alike car is refused (`Not your car`). Same hold and wrist checks as the phone path. Kill switch: delete the key in the car (*Controls → Locks*). The watch usually can't read the car's Bluetooth name (Garmin scans passively), so it may pick a car by Tesla's shared beacon. That choice isn't trusted: every candidate, including for the home screen's lock-state read, must pass the signed handshake with your pinned car key, and the watch moves on to the next beacon otherwise. Setup (no car key yet) only accepts a car right next to the watch (signal better than -60 dBm). The lock-state read used for the screen is unsigned (as in Tesla's tool), so it can only change what's **shown**, never what's done. The home button may **switch** from the phone way to Bluetooth (or back), once. **Lock** switches on any failure to get an answer (no 202 within 12 s, network errors, 5xx, a failed job). **Unlock** switches only when the request certainly never left the watch (no phone link, still waiting in the watch's queue, the watch's own checks) or the server's job has ended without confirming it (car didn't wake, may-have-run, Tesla refused, …: the same action again), and only within 45 s of the press: if the server might still run the unlock (timeouts), the watch doesn't also unlock over Bluetooth, so there's no unlock the watch reported as failed and no surprise unlock later. A request still waiting in the watch's queue is dropped on a switch. Bluetooth → phone: only if nothing was sent, never after you declined the watch's Bluetooth prompt or pressed BACK, unlock within 45 s (the server then applies its own start/act deadlines, T14, so such an unlock lands at most ~2 min after the press). A refusal the server made (401 revoked, 403 not allowed, 429, `disabled`, `expired`) never switches. Lock/unlock are idempotent, so a switch can't do the opposite. The unlock checks (feature allowed by the server, on wrist, hold) run once before either way. With the phone connected, a Bluetooth unlock is reported to the server (email) before the app closes. With the phone connected, the home screen also does the read-only Bluetooth lock-state read; like before, a faked state can only change which of Lock/Unlock the button offers (the screen then says **via Bluetooth**), and you still confirm it; it's kept only while fresh (1 min), only over **older** data (never over a newer server copy or a lock/unlock confirmed since), and never across app opens: only a lock/unlock the car **signed** (or the server confirmed) is kept over an older server copy. While a phone unlock may still be on its way at the server (2 min after it was sent, unless confirmed), the home Lock goes through the server too, so the server keeps them in order. A command still waiting in the watch's queue (behind another request) is dropped on BACK or a switch, and one that waited over 10 s is never sent (it would be signed as fresh). A START press or tap that began on another screen (e.g. "All set" closing back to home) is ignored by the home screen. The watch's Bluetooth debug log goes to the server through the phone (`POST /v1/debug`): signed like every route, 1.8 KB and 30 uploads/hour at most, printable text only (no control characters), written to the API log as `watch_debug`; it never acts or emails. The log holds steps, sizes, timings, signal strengths and codes, never keys, session keys or the VIN (by design: only those values are ever written; `BleTest.mc` checks message summaries carry no key bytes). Sent as plain ASCII. Bluetooth locks/unlocks are reported to the server later (`POST /v1/events`: signed, allow-list `lock`/`unlock`, time within 14 days, 60/hour); the server only logs and emails, it never acts on a report. Only a reply the car **signed and encrypted** counts as "Done"; anything unsigned can only mean "failed" or "Not confirmed by car — check the car" (a relay can't fake a lock). The car's key is learned only during setup/check in the car (pinned), and a different key is refused before any key math. |
| T17 | **Someone changes the key page** (`key.<your domain>` on Cloudflare Pages) | It holds only the **public** key: nothing secret to steal. Swapping it can't give anyone your car: Tesla only uses a key after `register` (needs your Tesla Client Secret, which is in AWS) **and** your approval in the Tesla app near the car. `admin register` refuses to continue if the page doesn't serve exactly the public half of the key stored in AWS (tested). Cloudflare account: two-step sign-in on. Run `make admin ARGS=check-keypage` right before approving a key in the Tesla app. |
| T18 | **The shared key edition** (Watch Key for Tesla, [docs/KEY-EDITION.md](docs/KEY-EDITION.md)) is installed by strangers | Separate app id; only the Bluetooth permission (the build has no network code at all: `make -C watch key` compiles without `Communications`); no server address, pairing, secrets or owner data in its sources or resources; it can only talk to the car whose key card added it (T16 rules: signed commands, pinned car key, setup only next to the car). Unlock: hold + on-wrist + an *Allow unlock* setting (no server switch). A changed VIN means a new car: not ready, the old car's pinned key and lock state are cleared, and the key must be set up again in the new car. A cleared or invalid VIN means no car at all (no Lock/Unlock) until a valid one is entered. Tested in `test-key/KeyTest.mc`. No reports or emails (nothing leaves the watch); kill switch = delete the key in the car. Shared code is split so the owner's edition keeps its server checks (`Edition.unlockAllowed`). | Bluetooth actions of a friend are not logged anywhere: accepted (it's their car, and the car has its own key list). |
| T13 | **A watch clock that's wrong locks you out** | The server answers `clock` (not `auth`), and the watch says "Watch clock is off. Sync with phone." |

---

## Accepted risks (known and deliberate)

| Risk | Why it's accepted | Fallback |
|---|---|---|
| **Flooding can block you for a while.** Anyone can flood the public API; the edge limit (2 req/s, shared) then answers you with "Too many commands" too. | Per-IP blocking needs AWS WAF on a REST API: about $5–10/month, double the whole budget. A flood can't make the car do anything. | The Tesla phone app and the key card always work. |
| **The API function can read the Tesla login** (to show cached status), not just the worker. A full takeover of the API code could use the login. | Splitting it would need a third function. The API still can't read the car's private key, and without that key the car refuses commands. | Remove the key from the car (Locks screen). |
| **The first Bluetooth setup trusts the car that answers.** Setup pins the public key of the car that completes the signed handshake. A fake "car" right next to you (stronger than −60 dBm, i.e. inside your car) during that one-time setup could get pinned and later fake "Done" and lock states. | There's no out-of-band way to learn the car's key (Tesla doesn't expose it). Setup only accepts a car inside −60 dBm, and the key card tap + on-screen Confirm happen on the real car. | Check the car after the first Bluetooth lock. Remove and set up again if in doubt. |
| **The Bluetooth lock-state read is unsigned** (as in Tesla's own tool). The handshake proves your car is on the link, but a relay could alter the state shown. | Only changes what's **shown** ("Lock state via BT"), never what's done. | Commands always need the car's signed answer. |
| **The Bluetooth key is a full "driver" key, stored in the watch app's normal storage.** If someone copied it off the watch, special software could use it like a phone key (including driving). The email for a Bluetooth unlock only arrives once the watch is back near its phone. | Tesla has no unlock-only role, and Garmin gives apps no secure key storage. Lock/unlock without a phone is the whole point. | Turn on **PIN to Drive**. Delete the key in the car if the watch is lost or serviced. |
| **Holding the watch near its paired phone is enough to unlock** (with the wrist check on, it must also be worn). | Garmin watches have no PIN or biometric API for apps. | Hold-to-confirm, the instant unlock email, and `admin revoke`. |

---

## The security review (must pass before unlock is switched on)

Re-run parts **b** and **d** after any server change.

### a. Threats written down
The table above. ☐ Re-read it and check nothing about your setup is different.

### b. Automated scanners

```bash
make check     # from the repo root: secret scan, tests (incl. break-in cases), gosec, govulncheck, checkov
```

IAM Access Analyzer's account analyzer isn't available on the Free plan. Instead, after the first deploy, `make security` checks that the only public things are the 6 routes, and that the key file served is a public key only.

### c. Two code reviews
1. Claude Code's built-in `/security-review` on the repository.
2. A fresh, independent reviewer that gets the code but not the author's reasoning, so it doesn't just agree.

### d. Attack the live server

```bash
make security      # from tesla-remote/: scanners, then the attack test against the live server
```

It tries, and expects to be refused:
- no signature, a fake signature, unknown routes
- 5 wrong pairing codes followed by the right one (lockout)
- a flood on the pairing route
- reusing a pairing code
- a replayed request, an old one, a future-dated one
- a signature for `lock` used to send `unlock`
- an unknown command, each disabled command, an out-of-range value
- an oversized body, a garbled body, someone else's job
- a request from a watch right after `revoke`

It never sends a command that reaches the car. ☐ All PASS. ☐ The alert emails arrived, marked as the test ("security test: pairing attempt blocked", "security test: temporary watch added") plus the refused-request alarms.

### Pass rule
Every high or medium problem is fixed and re-tested. Only then add `unlock` to `features` and `terraform apply`.

---

## Review results

| Date | What | Result |
|---|---|---|
| 2026-11-30 | b. `make check`: tests with race detector, golangci-lint incl. gosec (0 issues), govulncheck (no vulnerabilities), checkov (0 failed; skips explained), gitleaks (no leaks) | ✅ Pass |
| 2026-11-30 | c. Independent code review (a fresh reviewer with no design notes) | ✅ No critical or high issues. Medium: (M1) a late unlock after the watch gave up → **fixed** with job age limits (T14); (M2) mistyped `revoke` reported success → **fixed**; (M3) flood lockout → **accepted** (above). Low: KMS-cost flood, Tesla-cost limits, IAM scope (per-purpose KMS, worker key limits), token refresh race (lease), duplicate job run, `admin login` abort, noisy alarms, lockout deleting a fresh code, http server URL → **all fixed**, each with a test where possible. Wrist check now on by default. |
| 2026-11-30 | Correction found while building the pretend car: an earlier note said a fake car "can't produce" a valid handshake. It can (signed with its own key). **Fixed:** the watch now saves your car's key at setup and refuses any other (`wrong_car`, tested in `PretendCarTest.mc`). | ✅ Fixed |
| — | Bluetooth key: real-car test (setup, lock, unlock, removed key refused) | ☐ to do (needs the car) |
| 2026-12-01 | b. `make check` (all pass) + live AWS check: exactly 6 routes, default endpoint off, TLS 1.2+, throttles on, no function URLs, each function callable only by its one source, run limit 2, both buckets private | ✅ Pass |
| 2026-12-01 | c. Independent reviewer (fresh, code only) on 0.5–0.6 (Bluetooth key, `/v1/events`, VIN, key page) | ✅ No critical/high. **M1** (a Bluetooth relay could fake a "Locked ✓" with an unsigned reply) → **fixed**: only signed replies count, WAIT isn't "done", forged-reply tests. Lows → **fixed**: L1 Bluetooth state labelled "unverified" + a press never does the opposite of what the button showed; L2 car key pinned only by the setup check, lock/unlock refused without a pin; L3 pin compared before any key math, unsigned "not paired" no longer resets setup; L4 sent-but-unconfirmed actions are reported and emailed; L5 a press queued behind a failed state read is dropped, not fired late; L7 `admin check-keypage`. L6 (copyable driver key) stays an accepted risk. |
| 2026-12-01 | c. Independent re-review of the fixes | ✅ M1, L1–L5, L7 closed. New lows N1 (after sending, an unsigned refusal now also shows "Not confirmed") and N2 (log confirms the exact entry) → **fixed**. N3: a car that ignores the encrypted-reply flag would show "Not confirmed" (safe) → check in the real-car test. |
| 2026-12-01 | c. Claude Code `/security-review` | ✅ No finding at confidence ≥ 8/10; the one medium below the bar was M1 (fixed above). | ☐ to do (run after the first commit) |
| 2026-12-01 | d. `make security` against the live server (after deploying 0.7.0) | ✅ **23/23 refused as expected**: no/fake signature, unknown routes, public key only, pairing lockout + throttle + one-use code, replay, old/future requests, lock→unlock signature reuse, unknown/disabled/out-of-range commands, oversized/garbled bodies, someone else's job, unsigned/forbidden/altered Bluetooth reports, revoked watch. Alerts delivered (4, 0 failed): pairing locked, new watch paired, AuthRejected and CommandRefused alarms. |
| 2026-12-01 | d. `make security` after the protobuf update deploy | ✅ **22/22** on the second run (no "disabled command" check now: every feature is on). The first run had 2 test-timing failures, not server holes: the revoked-watch request was stopped by the gateway's 2 req/s limit before reaching the server (so revoke wasn't really tested), and a 6-request pairing burst slipped past the approximate edge throttle (the app still refused all 6). **Fixed in `attacktest`:** 4 s pause before the revoke check, 12-request flood. |
| 2026-12-01 | d. `make security` after deploying 0.7.4 (clearer emails) | ✅ All attacks refused; alerts delivered (0 failed), AuthRejected alarm fired. The pairing-flood throttle check failed again: all 13 requests in ~1 s got past the edge throttle (the app refused all 13). Throttle is approximate, so with the owner's OK: the flood check now **fails** if any request isn't refused and only **warns** if the throttle didn't trigger; T4 corrected. |
| 2026-12-01 | c. Independent reviewer (fresh, code only) on watch 0.7.5 (slow-link waits, clock anchor) | **High** (a relay faking an early first chunk could stretch a command's life from 15 s to ~50 s) → **fixed**: shift capped at 10 s, worst case 25 s, T16 updated, tested. **Medium** (the car's chatter kept "line busy" true, so every failure took 40 s) → **fixed**: only a reply addressed to us (or our own sending) extends the wait. Low: per-message start times in one chunk → **fixed**; chunk timing moved into `Framer` and unit-tested. Open: the pretend car still answers instantly, so the waits are proven only at the car. |
| 2026-12-01 | c. Independent reviewers (two, fresh) on watch 0.8.0 (phone/Bluetooth switching, debug upload route) | Nothing lets anyone else control the car. **Serious** (also in older builds): a command waiting behind another phone request was sent after BACK, signed as fresh, so an unlock could land late → **fixed** (dropped on BACK/switch, never sent after 10 s). Medium: unlock switching while the server might still run it; mixed-route ordering; Bluetooth read hiding newer data; route label vs press; non-ASCII debug lines → **all fixed**, tested. |
| 2026-12-01 | c. Independent security review of the key edition split (T18) | ✅ Nothing serious: no path to the owner's car, server or data; no personal data in the key build. Medium: a cleared or mistyped VIN left the key working for the old car → **fixed** (no car until a valid VIN; a new VIN clears the old car's pinned key and lock state), tested in `test-key/`. Minors fixed: settings change in the glance, VIN hint on a failed check, "Unlock is off" label, signing/server code moved out of the key build. |
