# Garmin projects

My Garmin watch apps, plus the small AWS pieces some of them need, in one repo.

| Project | What it is |
|---|---|
| [tesla-remote](tesla-remote/) | Control my Tesla Model 3 from my Forerunner 970: status, lock/unlock, climate, charging, Sentry |

## Start here

| I want to… | Read |
|---|---|
| Set up this computer for Garmin development | [Shared setup](#shared-setup-once-per-computer) below |
| Set up the Tesla app end to end | [tesla-remote/docs/SETUP.md](tesla-remote/docs/SETUP.md) |
| Run all tests (same as GitHub) | `make check` · [docs/testing.md](docs/testing.md) |
| Review the watch UI | [docs/testing.md → Reviewing the watch UI](docs/testing.md#reviewing-the-watch-ui) |
| Read logs | [tesla-remote/docs/LOGS.md](tesla-remote/docs/LOGS.md) |
| Know what it costs | [tesla-remote/docs/COSTS.md](tesla-remote/docs/COSTS.md) (about $2.35/month) |
| Use AWS for another project | [docs/aws.md](docs/aws.md) |
| Start a new app | [docs/new-app.md](docs/new-app.md) |
| Rules for AI agents / contributors | [CLAUDE.md](CLAUDE.md) |

## Shared setup (once per computer)

1. **Connect IQ SDK:** download *SDK Manager* from <https://developer.garmin.com/connect-iq/sdk/>. Sign in, install the latest SDK, and download the **Forerunner 970** device.
2. **VS Code extension:** "Monkey C" by Garmin.
3. **Developer tools:**

   ```bash
   brew install go golangci-lint gitleaks pre-commit terraform
   uv tool install checkov==3.4.11     # same version as CI (Homebrew's build skips some rules)
   go install github.com/terraform-linters/tflint@v0.59.1
   ```

   Then the current AWS CLI (from AWS's official installer) and sign in:

   ```bash
   curl -fsSL https://awscli.amazonaws.com/v2/install.sh -o /tmp/aws-install.sh && bash /tmp/aws-install.sh
   aws login --profile garmin
   ```

4. **Signing key** (one for all apps; **back it up in your password manager**: you need the same key to update an app):

   ```bash
   make devkey
   ```

5. **Commit checks:**

   ```bash
   make hooks
   ```

## Layout

```
garmin/
  CLAUDE.md            rules for agents and contributors
  Makefile             make check | hooks | devkey
  scripts/check.sh     the test pipeline (local == GitHub Actions)
  .github/workflows/   CI
  docs/                repo-wide guides (AWS, testing, new app)
  platform/aws/        account-wide AWS: state bucket, audit trail, budget
  shared/              reusable Monkey C code (when a 2nd app needs it)
  tesla-remote/        the Tesla app (watch/ server/ infra/ docs/)
  .developer_key       your signing key (git-ignored; back it up!)
```
