# Tesla Remote for Forerunner 970

Control your Tesla from your Garmin watch: see status, lock/unlock, warm up or defrost, and manage charging and Sentry Mode. It's built to be **secure**, **one-thumb easy**, and **light on battery and data**.

```
 Forerunner 970 ──Bluetooth──▶ Phone (Garmin Connect) ──HTTPS──▶ Your AWS server ──▶ Tesla Fleet API ──▶ Car
                                                                  • checks the watch's signature
                                                                  • holds the Tesla login + car key (encrypted)
                                                                  • signs the command
```

**Why a server?** Since 2024, Teslas only obey commands signed with a key the car trusts. A watch has no safe place for that key, so a small server you own keeps it and signs for you. It's "serverless" on AWS, so it costs about $0–2/month.

## Folders

| Folder | What's inside |
|---|---|
| `watch/` | The Garmin app (Monkey C) |
| `server/` | The Go code: API, background worker, `admin` laptop tool, attack tests |
| `infra/` | Terraform for AWS: encrypted storage, Lambdas, HTTPS, alerts, dashboard |
| `docs/` | [Setup guide](docs/SETUP.md) · [How it works](docs/ARCHITECTURE.md) · [Costs](docs/COSTS.md) (~$3.20/mo) · [Logs](docs/LOGS.md) |
| `SECURITY.md` | Threats, defenses, review results, "If I think it's hacked" checklist |

## Quick start

- **Set it up for real:** follow [docs/SETUP.md](docs/SETUP.md) step by step (about an hour, mostly clicking).
- **Try the watch app with a pretend car** (no AWS or Tesla needed):

  ```bash
  make -C tesla-remote local
  ```

  It prints a pairing code. In the Garmin simulator, open the app settings, set Server URL to `http://127.0.0.1:8080`, enter the code, then run:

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
