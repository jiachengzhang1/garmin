# Tesla Remote for Forerunner 970

Control your Tesla from your Garmin watch: see status, lock/unlock, warm up or defrost, and manage charging and Sentry Mode. It's built to be **secure**, **one-thumb easy**, and **light on battery and data**.

```
 Forerunner 970 ──Bluetooth──▶ Phone (Garmin Connect) ──HTTPS──▶ Your AWS server ──▶ Tesla Fleet API ──▶ Car
                                                                  • checks the watch's signature
                                                                  • holds the Tesla login + car key (encrypted)
                                                                  • signs the command
```

**Why a server?** Since 2024, Teslas only obey commands signed with a key the car trusts. A watch has no safe place for that key, so a small server you own keeps it and signs for you. It's "serverless" on AWS, so it costs about $0–2/month.

## Two apps, one code base

| | **Tesla Remote** (this README) | **Watch Key for Tesla** |
|---|---|---|
| For | Me (the owner) | Anyone with a Tesla and a Garmin watch |
| What it does | Status, lock/unlock, climate, charging, Sentry, from anywhere; plus a Bluetooth key | Lock/unlock next to the car (Bluetooth key) |
| Needs | Your own AWS server + a Tesla developer app ([SETUP](docs/SETUP.md)) | Nothing but the watch and the car's key card |
| Internet | Through the phone | None |
| Where | Private beta on the Connect IQ Store | Public on the Connect IQ Store |
| Guide | below | [docs/KEY-EDITION.md](docs/KEY-EDITION.md) |

Both are built from `watch/` (`monkey.jungle` and `key.jungle`) and share the Bluetooth key
([docs/BLE.md](docs/BLE.md)). Developers: [../docs/DEVELOPING.md](../docs/DEVELOPING.md).

## What it looks like

Forerunner 970 simulator, against the local pretend car:

| Home | Actions | Climate | Sending | Done | Unlocked |
|---|---|---|---|---|---|
| ![home](docs/screenshots/1-home.jpg) | ![actions](docs/screenshots/2-actions.jpg) | ![climate](docs/screenshots/3-climate.jpg) | ![sending](docs/screenshots/4-sending.jpg) | ![done](docs/screenshots/5-done.jpg) | ![unlocked](docs/screenshots/6-unlocked.jpg) |

## Controls

Every action works with the **buttons alone** (gloves, running) and with **touch**.

| Screen | Button | Touch | What happens |
|---|---|---|---|
| **Home**, car locked | **Hold START** (~1 s; an orange ring fills) | Press and hold the screen | Unlock. A quick press only shows a hint. |
| **Home**, car unlocked | Press **START** | Tap the screen | Lock |
| **Home** | **UP** | Swipe down | Refresh the status (never wakes the car) |
| **Home** | **DOWN**, or hold **UP** | Swipe up | Action list (Climate, Charging, Sentry, Refresh from car, Bluetooth key, Settings) |
| **Lists** | **UP / DOWN** move, **START** choose | Swipe, tap | Switches flip back by themselves if the car didn't do it |
| **Temperature / charge limit** | **UP / DOWN** change, **START** set | Tap top (+), bottom (-), middle (set) | |
| **Open charge port** | **Hold START** | Press and hold | Like unlock: a quick press isn't enough |
| **Sending / Waking car** | **BACK** closes | Swipe right | The command still finishes; home refreshes when you return |
| Anywhere | **BACK** | Swipe right | Go back / leave the app |
| **Bluetooth key set up** (phone or not) | Same as above. The top line says **via phone** or **via Bluetooth**, and the button carries the same icon | Same | On open the watch reads the real lock state from the car over Bluetooth. Car answered (it's near) or no phone → Lock/Unlock go straight over Bluetooth; the app closes after ✅. Otherwise they go through the phone, and **switch to Bluetooth by themselves** if the phone can't reach the car (and back to the phone if Bluetooth can't find the car). Phone away: **DOWN** = list starting with Lock / Unlock · Bluetooth. See [docs/BLE.md](docs/BLE.md) |
| Phone out of reach, no Bluetooth key | (greyed out: "Needs phone") | | Nothing is sent |

Without the phone, the watch always says so:
- The bottom line shows ⌀ **No phone**; the line above shows how old the data is (or the lock state read over Bluetooth).
- Phone-only features say **Needs phone** in the list; choosing one explains why instead of failing.
- UP (refresh) says "Refresh needs phone" rather than doing nothing.
- When the phone comes back: a green "Phone connected" and a fresh status.
- Every failure screen shows the problem **and what to do** (e.g. "No phone · Bring your phone closer.").

Built-in safety:
- Pressing twice sends one command.
- A hold that finishes after the car's state changed does nothing, rather than the opposite action.
- A request waits its turn instead of failing.

## Folders

| Folder | What's inside |
|---|---|
| `watch/` | The Garmin app (Monkey C) |
| `server/` | The Go code: API, background worker, `admin` laptop tool, attack tests |
| `infra/` | Terraform for AWS: encrypted storage, Lambdas, HTTPS, alerts, dashboard |
| `docs/` | [Setup guide](docs/SETUP.md) · [How it works](docs/ARCHITECTURE.md) · [Phone-free Bluetooth key](docs/BLE.md) · [Costs](docs/COSTS.md) (~$2.35/mo) · [Logs](docs/LOGS.md) |
| `SECURITY.md` | Threats, defenses, review results, "If I think it's hacked" checklist |

## Quick start

- **Set it up for real:** follow [docs/SETUP.md](docs/SETUP.md) step by step (about an hour, mostly clicking).
- **Try the watch app with a pretend car** (no AWS or Tesla needed):

  ```bash
  make -C tesla-remote local
  ```

  Then, in a second terminal, run this. The simulator build pairs by itself; see [docs/testing.md](../docs/testing.md) for two one-time simulator settings:

  ```bash
  make -C tesla-remote/watch sim
  ```

## Everyday commands

Run these from `tesla-remote/`. `make help` lists them all.

```bash
make check       # every test, linter and security scan (same as GitHub Actions)
make local       # local server with a pretend car, for the watch simulator
make deploy      # build the server and apply Terraform
make logs        # live server log;  make audit = table of commands & security events
make security    # scanners + attack test against the live server
```

## Feature switches

Turn features on or off in two places:
- **Server** (`features` in `infra/terraform.tfvars`): controls what's allowed at all.
- **Watch** (app settings, or Settings on the watch): controls what shows.

A feature works only if both allow it. **Unlock is off on the server until the [security review](SECURITY.md) passes.**
