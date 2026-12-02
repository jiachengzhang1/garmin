# Tesla on your Garmin watch

Two Connect IQ apps for Tesla owners, built from one code base, plus the small AWS backend one
of them uses.

<table>
<tr>
<td width="50%" valign="top">

### Watch Key for Tesla

<img src="tesla-remote/docs/store/key-cover-500.png" width="96" alt="Watch Key for Tesla icon">

**Your watch as a key for your own Tesla.** Lock and unlock standing next to the car, without
your phone. Set up once in the car with your key card.

- No account, no server, no internet: Bluetooth to your car only
- Hold to unlock, only while you wear the watch
- Tesla's own signed key protocol

**For:** anyone with a Tesla and one of [113 Garmin watches](tesla-remote/docs/KEY-EDITION.md#which-watches) · **Get it:** Connect IQ Store (in Garmin's review)
**Guide:** [docs/KEY-EDITION.md](tesla-remote/docs/KEY-EDITION.md)

</td>
<td width="50%" valign="top">

### Tesla Remote

<img src="tesla-remote/docs/store/cover-500.png" width="96" alt="Tesla Remote home screen">

**Full remote control from your wrist,** from anywhere: battery, lock state, temperatures;
lock/unlock, warm up, defrost, charging, Sentry. Includes the Bluetooth key.

- Talks to **your own** small AWS server (about $2/month), which holds the Tesla login and signs
  commands
- Signed requests, alerts, kill switch, attack tests

**For:** people who run their own server · **Get it:** build it yourself
**Guide:** [tesla-remote/README.md](tesla-remote/README.md) · [SETUP](tesla-remote/docs/SETUP.md)

</td>
</tr>
<tr>
<td align="center">
<img src="tesla-remote/docs/store/key-1-home.png" width="150" alt="Watch Key home: Locked, hold to unlock">
<img src="tesla-remote/docs/store/key-2-setup.png" width="150" alt="Watch Key setup: tap the key card">
</td>
<td align="center">
<img src="tesla-remote/docs/store/store-1-home.png" width="150" alt="Tesla Remote home">
<img src="tesla-remote/docs/store/store-3-climate.png" width="150" alt="Tesla Remote climate menu">
</td>
</tr>
</table>

Not made by or affiliated with Tesla, Inc. Open source under the [MIT License](LICENSE).

## Which Teslas?

Both apps' Bluetooth key uses Tesla's vehicle-command protocol, the one Tesla's own phone key
speaks.

| Car | Bluetooth key | Notes |
|---|---|---|
| Model 3 (all years, incl. 2024+ "Highland") | ✅ **Tested** | On a 2023 Model 3 |
| Model Y (all years, incl. 2025+ "Juniper") | ✅ Should work | Same platform and protocol as Model 3; not tested yet |
| Model S / X 2021 and newer | ✅ Should work | Supported by Tesla's SDK; not tested yet |
| Cybertruck | ✅ Should work | Tesla's SDK covers it; not tested yet |
| Model S / X before 2021 | ❌ No | Tesla: pre-2021 Model S and X "do not support this new protocol" |

Adding the key needs the car's **key card or key fob** tapped on the console, then Confirm on the
car's screen. Keep the car's software up to date. Tried it on a car marked "should work"? Please
open an issue saying whether it worked (and, if not, what the watch said, and at which step). Sources: Tesla's [vehicle-command](https://github.com/teslamotors/vehicle-command) SDK and
its [tesla-control](https://github.com/teslamotors/vehicle-command/blob/main/cmd/tesla-control/README.md)
guide.

## Which docs do I need?

| I want to… | Read |
|---|---|
| Use Watch Key for Tesla | [KEY-EDITION.md](tesla-remote/docs/KEY-EDITION.md): 5-minute setup in the car |
| Run my own Tesla Remote | [SETUP.md](tesla-remote/docs/SETUP.md) (about an hour, mostly clicking) |
| Know how the Bluetooth key works, and its limits | [BLE.md](tesla-remote/docs/BLE.md) |
| Know how it's kept safe | [SECURITY.md](tesla-remote/SECURITY.md): threats, defenses, review results |
| Build, test, change or release the apps | [docs/DEVELOPING.md](docs/DEVELOPING.md) |
| Run all tests (same as GitHub) | `make check` · [docs/testing.md](docs/testing.md) |
| Read logs, know the costs | [LOGS.md](tesla-remote/docs/LOGS.md) · [COSTS.md](tesla-remote/docs/COSTS.md) |
| Use AWS for another project, start a new app | [docs/aws.md](docs/aws.md) · [docs/new-app.md](docs/new-app.md) |
| Rules for contributors and AI agents | [CLAUDE.md](CLAUDE.md) |

## Quick start for developers

Full guide: [docs/DEVELOPING.md](docs/DEVELOPING.md). The short version, on a Mac with Garmin's
Connect IQ SDK (and its devices) and Java 21 installed:

```bash
make devkey                          # signing key (back it up)
make hooks                           # commit checks
make -C tesla-remote/watch sim-key   # Watch Key in the simulator, with a pretend car
make check                           # every test, linter and scan (same as CI)
```

## Layout

```
garmin/
  tesla-remote/        both Tesla apps
    watch/             Monkey C: source/ (shared), source-phone/ (Tesla Remote), source-key/ (Watch Key)
    server/            Go: API, worker, admin tool, attack tests (Tesla Remote)
    infra/             Terraform for AWS (Tesla Remote)
    docs/              setup, Bluetooth key, security, logs, costs, store images
  docs/                repo-wide guides: developing, testing, AWS, new app
  platform/aws/        account-wide AWS: state bucket, audit trail, budget
  scripts/check.sh     the test pipeline (local == GitHub Actions)
  shared/              reusable Monkey C code (when a 2nd app needs it)
  CLAUDE.md            rules for contributors and agents
```

## License

[MIT](LICENSE). Use it, change it, share it; keep the copyright notice. It comes with no warranty:
these apps can lock and unlock a car, so read [SECURITY.md](tesla-remote/SECURITY.md) and test
with your own car before you rely on them.
