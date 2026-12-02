# Developing: set up, build, test, release

For anyone who wants to change the watch apps or the server. If you only want to **run your own
Tesla Remote** (your own server, your own car), follow
[tesla-remote/docs/SETUP.md](../tesla-remote/docs/SETUP.md) after the setup below.

## The two apps (one code base)

| | **Tesla Remote** | **Watch Key for Tesla** |
|---|---|---|
| What | Full remote: status, lock/unlock, climate, charging, Sentry, plus a Bluetooth key | Only the Bluetooth key: lock/unlock next to the car |
| Needs | Your own AWS server + a Tesla developer app | Nothing: just the watch and the car's key card |
| Watch permissions | Internet (through the phone) + Bluetooth | Bluetooth only |
| Store | Private beta (owner only) | Public |
| Build file | `watch/monkey.jungle` + `manifest.xml` | `watch/key.jungle` + `manifest-key.xml` |
| Docs | [README](../tesla-remote/README.md), [SETUP](../tesla-remote/docs/SETUP.md) | [KEY-EDITION](../tesla-remote/docs/KEY-EDITION.md) |

Both share the Bluetooth key (Tesla's vehicle-command protocol, written in Monkey C and checked
byte-for-byte against Tesla's Go library) and the screens around it.

## 1. Set up your computer (once)

Tested on macOS with Homebrew. The scripts assume the Connect IQ SDK's macOS paths.

1. **Java 21** (Garmin's compiler needs it): `brew install openjdk@21`. The Makefiles find it.
2. **Connect IQ SDK:** install *SDK Manager* from <https://developer.garmin.com/connect-iq/sdk/>,
   sign in, install the latest SDK, and download devices: at least **Forerunner 970** (the
   default target). For the all-watches sweep (`make test-devices`), download all watches.
3. **Editor:** VS Code with Garmin's "Monkey C" extension.
4. **Server and infrastructure tools** (only if you work on `server/` or `infra/`):

   ```bash
   brew install go golangci-lint gitleaks pre-commit terraform
   uv tool install checkov==3.4.11     # same version as CI (Homebrew's build skips some rules)
   go install github.com/terraform-linters/tflint@v0.59.1
   ```

   To deploy, also the AWS CLI (AWS's official installer) and a sign-in to your AWS project:

   ```bash
   curl -fsSL https://awscli.amazonaws.com/v2/install.sh -o /tmp/aws-install.sh && bash /tmp/aws-install.sh
   aws login --profile garmin
   ```

5. **In the repo**, a signing key and the commit checks:

   ```bash
   make devkey   # .developer_key: back it up! Updates to a published app need the same key
   make hooks    # secret scan, gofmt, go vet, terraform fmt before every commit
   ```

## 2. Where the watch code lives

All under `tesla-remote/watch/`:

| Folder / file | What | In which build |
|---|---|---|
| `source/` | Shared: screens, progress, settings, cache, timers | both |
| `source/ble/` | The Bluetooth key: Tesla protocol, crypto, Bluetooth link, setup screens | both |
| `source-phone/` | Tesla Remote only: server client, signing, home screen, menus, phone↔Bluetooth switching | Tesla Remote |
| `source-key/` | Watch Key only: app, home screen, VIN setting, stubs for the server parts | Watch Key |
| `source-real/` | Real Bluetooth | watch builds |
| `source-sim/` | Pretend car (speaks the real protocol) + the sweep's autopilot | simulator builds only |
| `test/`, `test-key/` | Unit tests (Tesla Remote / Watch Key) | test builds |
| `resources/` | Shared strings, icon | both |
| `resources-phone/`, `resources-key/` | Each app's name, settings and its own texts (texts only Tesla Remote uses go in `resources-phone/strings`: the public package is ~90 KB per watch and must stay under the 10.4 MB browser upload limit) | one each |
| `resources-sim/`, `resources-key-sim/` | Simulator presets (local server, made-up test VIN) | simulator |
| `tools/` | Device sweep, run-as-another-watch, icon generator | — |

Rules: all UI text in `resources/strings`; black backgrounds; use `Later` (one shared timer),
never `Timer.Timer`; strict type checking (`-l 3`). Full list: [CLAUDE.md](../CLAUDE.md).

**One layout for 113+ screens** (`source/Screen.mc`):

| Use | Why |
|---|---|
| `Screen.c(colour)` for every foreground colour | black-and-white watches (Instinct): any colour becomes white |
| `Screen.y(dc, 0.4)` for positions | keeps everything below the Instinct's sub-screen window |
| `Screen.fit(dc, text, font, w, h)` for any text that can wrap | never cut to nothing on small screens |
| a compact layout when `h - Screen.top() < Screen.COMPACT` | screens up to 280 px: one-line headers, small font, text gets the room |
| `Screen.px(dc, n)` for sizes designed at 454 px | icons and spinners scale |

## 3. Build and try it

```bash
cd tesla-remote/watch
make build       # Tesla Remote, strict types
make key         # Watch Key for Tesla, strict types (compiles without internet permission)
```

**Watch Key in the simulator** (pretend car, test VIN preset, nothing else needed):

```bash
make sim-key
```

*Set up key* → START → START → START → home shows **Locked**.

**Tesla Remote in the simulator** needs the local pretend-car server in a second terminal:

```bash
make -C tesla-remote local
```

```bash
make -C tesla-remote/watch sim
```

Simulator settings (once): *Settings → Glance Launch Mode → Launch in Normal Mode*, and untick
*Use Device HTTPS Requirements*. *File → Reset All App Data* starts over. More in
[testing.md](testing.md).

**As another watch:** `tools/sim-device.sh venu3` (after one `make test-devices` run).

**Every screen on one watch, no clicking:** the sweep's autopilot build (`bin/devtest/<id>-auto.prg`,
made by `tools/test-devices.sh <id>`) runs set up → lock → unlock against the pretend car, then shows
each other screen for 4 s (set up, key card, all set, sending, done, failed, safety tips):
`monkeydo bin/devtest/<id>-auto.prg <id>`. The log prints `AUTOPILOT …` and `GALLERY n`.

## 4. Test

```bash
make -C tesla-remote/watch test          # both apps' unit tests (simulator must be open)
make check                               # everything, same as GitHub Actions
make -C tesla-remote/watch test-devices  # Watch Key on every watch in the SDK (slow)
```

`test-devices` builds Watch Key for every watch on Connect IQ 3.1+, runs its unit tests on each
watch's simulator profile, then runs the **real app** with an autopilot (set up, check, read, lock,
unlock against the pretend car) under that watch's memory limit. Results with peak memory:
`watch/bin/devtest/results.tsv`. Server tests, attack tests and CI: [testing.md](testing.md).

## 5. Add a watch to Watch Key for Tesla

1. Its Connect IQ must let apps use Bluetooth (`Toybox_BluetoothLowEnergy` in the SDK's
   `Devices/<id>/<id>.api.debug.xml`; the sweep only picks those). The simulator uses a pretend car,
   so it can't catch a watch without Bluetooth by itself.
2. `tools/test-devices.sh <device-id>` must say `PASS` (it reports peak memory; keep 20 KB+ spare;
   the tightest today are the 123 KB watches at about 96 KB).
3. Look at its screens: `tools/sim-device.sh <device-id>`, or the autopilot's screen gallery.
4. Add `<iq:product id="<device-id>"/>` to `manifest-key.xml`. If it runs an older Connect IQ
   than `minApiLevel`, lower that too (3.1.0 is the floor: Bluetooth).
5. `make check`, then release a new version.

## 6. Release

| | Tesla Remote (private beta) | Watch Key for Tesla (public) |
|---|---|---|
| Build | `make -C tesla-remote/watch release` → `bin/TeslaRemote.iq` | `make -C tesla-remote/watch key-release` → `bin/WatchKey.iq` |
| Upload | Connect IQ developer dashboard → the app → *Upload New Version* | same, on its own app |
| Review | none: live after ~25 min | Garmin reviews every version (up to 3 days) |
| Then | *Download* → Add to device → sync the watch | listed in the store when approved |

The version number must go up each time. Store listing text can't contain `<` or `>`.

## 7. The server (Tesla Remote only)

Go, in `tesla-remote/server/`; Terraform in `tesla-remote/infra/`. `make -C tesla-remote local`
runs it on your Mac with a pretend car. Deploying needs your own AWS project and Tesla developer
app: [SETUP.md](../tesla-remote/docs/SETUP.md), [aws.md](aws.md).

## 8. Before you open a pull request

- `make check` passes (it's what CI runs; the watch stage runs only on a Mac with the SDK).
- Anything that can act on a car: a test that tries to break it, and a line in
  [SECURITY.md](../tesla-remote/SECURITY.md).
- No secrets, VINs, emails or personal domains in the code, docs or logs.
- Docs updated (plain language), and a CHANGELOG entry.
