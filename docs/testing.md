# Testing, CI and reviewing the UI

## The pipeline: same on your Mac and on GitHub

```bash
make check                        # everything
scripts/check.sh tesla-server     # one stage (secrets, platform, tesla-server, tesla-infra, tesla-watch)
```

| Stage | What runs |
|---|---|
| `secrets` | gitleaks over the folder and the whole Git history |
| `platform` | Terraform fmt/validate + checkov for `platform/aws` |
| `tesla-server` | gofmt, go vet, unit tests with the race detector (incl. "try to break in" tests), golangci-lint with gosec, govulncheck, build Lambda zips |
| `tesla-infra` | Terraform fmt/validate, tflint, checkov |
| `tesla-watch` | Monkey C build with strict types, unit tests in the simulator (skipped if the SDK isn't installed) |

**GitHub Actions** (`.github/workflows/ci.yml`) runs the same stages on every push and pull request. The watch stage runs only on your Mac, because Garmin's SDK needs a sign-in to download.

**Dependency updates.**
- Dependabot opens **one grouped PR per kind** (Go modules, Terraform providers, GitHub Actions) on Monday mornings, and only for releases at least 5 days old. Security fixes come at once.
- CI also runs on `main` every Sunday, so if a tool changes under us, `main` breaks first and gets fixed once, before Monday's PRs.
- A Dependabot PR that fails on something unrelated was probably opened against an older `main`: comment `@dependabot rebase` on it to re-run it on the current one.

**Before every commit**, the pre-commit hooks (`make hooks`, once per clone) run a secret scan, a private-key block, gofmt, go vet and terraform fmt.

**After any server deploy**, run the live attack test: `make -C tesla-remote security`.

## Reviewing the watch UI

| Way | When | How |
|---|---|---|
| **1. Garmin simulator + pretend car** | Every UI change. No AWS or Tesla needed. | Terminal 1: `make -C tesla-remote local` (pretend car, pairing code `123456`). Terminal 2: `make -C tesla-remote/watch sim`. The simulator build is preset to `http://127.0.0.1:8080` and that code, so it pairs by itself. **Simulator settings (once):** *Settings → Glance Launch Mode → Launch in Normal Mode*, and untick *Settings → Use Device HTTPS Requirements* (the real watch requires HTTPS; the local test server is plain HTTP). Touch works with the mouse: click = tap, press-and-hold = hold, drag up = next page, drag right = back. *File → Reset All App Data* starts over from pairing. |
| **1b. Failure and edge cases** | Before release | Make the pretend car refuse commands: `cd tesla-remote/server && go run ./cmd/api -local -pair-code 123456 -fail sentry_on,charge_start` (switches must flip back). Phone away: *Settings → Connection Type → BLE → Not Connected* (button greys out, recovers by itself on *Connected*). Re-pair screen: restart the local server (it forgets the watch). Off-wrist: the simulator has no heart rate, so with "Unlock only on wrist" on, unlock is refused. Note: *Reset All App Data* keeps settings; *Delete All Apps* starts truly fresh. |
| **1c. Phone away** | After UI changes | *Settings → Connection Type → BLE → Not Connected* **while the home screen is showing**: within 3 s ⌀ "No phone", "Last data …", grey "Needs phone" button. START → "Needs phone or BT key"; UP → "Refresh needs phone"; DOWN → list with "Needs phone" items, choosing one explains why. Back to *Connected* → green "Phone connected" + refresh. Inside Climate, disconnect then pick Warm up → failure screen with a phone icon and "Bring your phone closer." |
| **1d. Bluetooth key (pretend car)** | After BLE changes | The simulator build includes a pretend car (`tesla-remote/watch/source-sim/`) that speaks the real protocol. With the phone connected open the app once (it learns the VIN), then *BLE → Not Connected*: "Bluetooth key not set up" → press the grey button → *Set up* → START → START → ✅ → back to home by itself ("Bluetooth key ready"; the menus must not still say *Set up*). Home then shows "Lock state from car (BT)", **via Bluetooth** at the top and the Bluetooth icon on "Hold to unlock" (with the phone connected: **via phone**, phone icon); DOWN → *Lock · Bluetooth* → ✅ → the app closes. Reconnect and reopen: the local server logs `ble_action`. Byte-level checks are in `watch/test/BleTest.mc` (vectors from Tesla's library), the end-to-end ones in `watch/test/PretendCarTest.mc`. The real test still needs the car: setup with the key card, lock, unlock, then delete the key in the car and check the watch says "Key not on the car". |
| **1e. Key edition (Watch Key for Tesla)** | After shared or `source-key/` changes | `make -C tesla-remote/watch sim-key` (pretend car, test VIN preset). *Set up key* → START → START → START → ✅ → home by itself with **Locked** and "Hold to unlock". DOWN → menu → *Remove from watch* → Confirm → BACK lands on home ("Set up key"). With an empty VIN (*File → Reset All App Data*, then build with `key.jungle`): "Add your car's VIN…", grey button. `make check` builds it too (proves no network code). |
| **2. Screenshots** | To compare designs or share | Simulator *File → Save Screenshot*. Test both *Settings → Display → light/dark* and the 970's 454×454 round screen. |
| **3. Simulator stress settings** | Before release | In the simulator: *Settings → Connection Type* off (→ "Can't reach your phone"); *Settings → Low battery*; *Simulation → Heart rate* off (→ "Put the watch on to unlock"). |
| **4. On the watch** | Final check | Sideload the `.prg` over USB, or use a private beta on the Connect IQ store. Check outside in sunlight, with gloves (buttons only), and with touch. |

### UI checklist

- ☐ Every screen works with **buttons only** and with **touch only**.
- ☐ Text readable at arm's length; nothing clipped by the round edge.
- ☐ Every state shows **icon + word** (not color alone).
- ☐ Unlock needs a hold; a short press explains how.
- ☐ Each failure shows a one-line plain-language reason.
- ☐ Nothing animates when idle (battery).
