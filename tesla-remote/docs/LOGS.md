# Logs: where to look

Everything the server does is logged in **CloudWatch**, encrypted, and kept 1 year. The commands below need you signed in to AWS (`aws login --profile garmin`) and use Region us-east-2. Run them from `tesla-remote/`.

## Quick commands

| I want to… | Run |
|---|---|
| Watch requests live | `make logs` |
| Watch wake-ups and commands live | `make logs-worker` |
| See a table of warnings and errors | `make logs-errors` |
| See a table of every command and security event | `make audit` |
| Change the time range | add `SINCE=1h`, `SINCE=7d`, … e.g. `make audit SINCE=7d` |
| See raw HTTPS hits (IPs, status codes) | `make logs-access` |
| Open the dashboard | `make dashboard` |

## In the AWS console

- **Dashboard:** *CloudWatch → Dashboards → tesla-remote*. It shows:
  - recent commands
  - rejected requests
  - security-event and Lambda charts
  - errors
- **Saved searches:** *CloudWatch → Logs Insights → Saved queries → tesla-remote/…*:

  | Search | Shows |
  |---|---|
  | `1-every-command` | each command and its result |
  | `2-unlocks-and-alerts` | everything that emailed you |
  | `3-rejected-requests` | possible attacks |
  | `4-errors` | crashes and errors |
  | `5-paired-and-revoked-watches` | watches added or cut off |

## What the events mean

Every log line is JSON with an `event` field:

| `event` | Meaning | Emailed? |
|---|---|---|
| `command_accepted` / `command_done` | A command was queued / carried out | Unlock, charge port open, Sentry off: yes |
| `command_failed` | It didn't happen (`code` says why: asleep, expired, key_missing…) | No |
| `command_refused` | A correctly signed request asked for a disabled/unknown command | **Yes:** someone may have your watch secret |
| `auth_rejected` | A real watch id with a wrong signature, a replay, or a wrong pairing code | **Yes**, at 2 in 5 minutes |
| `auth_probe` | Anonymous internet noise (no signature, unknown id) | No (dashboard only) |
| `rate_limited` | Too many commands in an hour | Yes |
| `device_paired` | A watch was paired | Yes |
| `watch_debug` | The watch's Bluetooth debug log, sent through the phone (`lines` = up to 60 lines). Read it with `make watch-log` (or saved query *6-watch-debug-log*). Steps, sizes, timings and codes only: never keys or the VIN | No |
| `ble_action` | The watch locked/unlocked the car **over Bluetooth** (no phone); reported later, when the phone reconnected. `at` = when it happened; `status` = `ok` (car confirmed) or `sent` (sent, never confirmed) | Unlock: yes. Anything `sent`: yes ("check the car") |
| `alert` | A copy of an email that was sent | (it is the email) |
| `token_refreshed` / `token_refresh_failed` | Weekly Tesla login refresh | Only on failure |

**Never in logs:** Tesla tokens, watch secrets, signatures, or your car's location.

## Emails: blocked or happened?

Every subject starts with "Tesla watch:" (app emails) or "ALARM:" (AWS alarms). The first words say which kind it is:

| Subject starts with | Meaning | What to do |
|---|---|---|
| `BLOCKED…` (app) or an alarm whose text starts `BLOCKED` | Someone tried something and the server **refused** it. Nothing ran. | Nothing, unless they keep coming (see the email) |
| `security test: …` | `make security` did this on purpose; its pairing codes are marked as test codes | Nothing |
| `NEW WATCH ADDED` | A watch **was** added and can control the car | If it wasn't you: `make admin ARGS='revoke <id>'` |
| `… unlocked`, `… sent` | A command **ran** | If it wasn't you: follow the email |
| `… MAY have …`, `NOT confirmed` | Sent, but the car never confirmed it | Check the car in the Tesla app |

