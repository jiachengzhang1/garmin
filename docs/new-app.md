# Starting a new Garmin app

A checklist so every app starts secure, cheap and consistent. (Setting up your computer, building
and testing: [DEVELOPING.md](DEVELOPING.md).)

1. **Folder:** `mkdir <app>` at the repo root, with `watch/`, plus `server/` and `infra/` only if it needs a backend.
2. **Watch app:** copy the skeleton from `tesla-remote/watch`:
   - `manifest.xml`: generate a NEW app id with `python3 -c "import uuid;print(uuid.uuid4().hex)"`
   - `monkey.jungle`, `Makefile` (it already points at the shared `../../.developer_key`)
   - `resources/strings`
3. **Reuse before rewriting:** request signing (`Signer.mc`), the API client (`Api.mc`), hold-to-confirm (`HoldTracker.mc`) and plain-language errors. When a second app copies one of them, move it into `shared/` as a Monkey Barrel.
4. **Backend (if needed):** follow [aws.md](aws.md) → "Adding a new app's AWS stack". Copy the Tesla server's patterns:
   - signed requests + nonce + allow-list
   - background jobs for slow work
   - an `admin` CLI
   - `attacktest`
5. **Pipeline:** add a stage to `scripts/check.sh` and a job to `.github/workflows/ci.yml`.
6. **Docs:** `README.md`, `docs/SETUP.md`, `docs/COSTS.md`, `docs/LOGS.md`, and `SECURITY.md` if it can act in the real world.
7. **Add it to the table** in the root `README.md`.
