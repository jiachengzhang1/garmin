# How it works

```
 Forerunner 970  ──Bluetooth──▶  Phone (Garmin Connect app)
   watch/                               │ HTTPS
                                        ▼
           car.<domain>  (API Gateway in us-east-2: 6 routes, throttled, TLS 1.2+)
           • /v1/…  watch API     • /.well-known/…public-key.pem  for Tesla
                                        │
                           ┌────────────┴─────────────┐
                           ▼                          ▼
                  Lambda "api" (Go)          Lambda "worker" (Go)
                  • checks signature          • wakes the car if needed
                  • allow-list, rate limit     • signs the command (Tesla's library)
                  • creates a job ─ async ──▶  • reads new status once
                  • reads cached status        • emails you on unlock
                           │                          │
                           ▼                          ▼
                 DynamoDB (KMS-encrypted)    Secrets Manager (KMS): client secret + car key
                 devices, jobs, nonces,              │
                 Tesla tokens (sealed), status       ▼
                                             Tesla Fleet API ──▶ Model 3
```

## A command, step by step
1. You press **START to lock**. The watch signs `POST /v1/commands` with body `{"p":"cmd=lock"}`.
2. The **api** function checks, in order:
   - the headers look right
   - the timestamp is within 60 s
   - the device exists
   - the signature is right
   - the nonce is unused
   - the command is on the allow-list and the arguments are valid
   - the rate limit isn't hit

   It saves a job and starts the **worker** in the background, then answers `202 {"job": "…"}` right away.
3. The watch checks `GET /v1/jobs/<id>` every 2 s and shows *Sending → Waking car → Talking to car → Done*.
4. The **worker**:
   - asks Tesla if the car is awake, and wakes it only if needed (up to ~75 s)
   - sends the signed command
   - reads the new status **once**
   - saves it in the job
5. The watch shows ✓ with a short buzz, and saves the new status for the home screen and glance.

## Why each choice

| Choice | Why |
|---|---|
| A server holds the car key | Teslas only obey signed commands. A watch has no safe key storage, and Garmin's crypto can't do Tesla's protocol. |
| Phone in the loop | Garmin apps reach the internet only through the phone's Garmin Connect app. |
| AWS serverless | No machine to patch. About $0 for one user. Strong built-in security (KMS, IAM, CloudTrail). Built-in edge throttling. |
| Go + Tesla's `vehicle-command` library | Official signing code instead of a homemade copy. |
| Job + polling instead of one long request | Waking the car can take a minute, longer than a phone/watch request should wait. |
| Status from `vehicle_data_cached` | Tesla's Nov 2026 endpoint returns the last known data **without waking the car**. That saves car battery and API credit. |
| Server trims status to about 250 bytes | Fast over Bluetooth, low watch memory, never hits Garmin's response-size limit. |
| Tesla tokens in DynamoDB (sealed with KMS), not Secrets Manager | The refresh token is **single-use**. DynamoDB's conditional write makes the swap safe when two copies run at once. |
| HMAC signature instead of an AWS authorizer | A watch can't do AWS SigV4. A per-device HMAC with nonce and timestamp is simple and strong. |
| One KMS key, encryption context `app=tesla-remote` + `purpose` | Each Lambda role can open only the kinds of secrets it needs. |
| Domain + DNS at Cloudflare (2 CNAME records, DNS only), no Route 53 | Cheapest at-cost `.com`, free DNS + DNSSEC, and the domain doesn't depend on this AWS project. Records are added by hand once, so Terraform needs no Cloudflare access key (one less secret). |
| Public key served by the API itself, all in us-east-2 | Your AWS project only allows one Region. This also removes CloudFront, an S3 bucket and a us-east-1 certificate: fewer parts, one domain. |

## Energy and cost

**Watch battery:**
- no background work
- the glance reads saved data only
- black backgrounds (AMOLED)
- the progress spinner runs only while a command is in flight

**Car battery:**
- status never wakes the car
- the car wakes only for a command, or "Refresh from car"
- no polling

**Tesla API** ($10/month credit): opening the app costs 1 data request (about $0.002). A command on a sleeping car costs about 1 wake + 1 command + about 10 state checks + 1 data read (about $0.04). Daily use stays far under the credit.

**AWS:** Lambda, DynamoDB, API Gateway and KMS for one user come to about $1–2/month. The KMS key itself is $1.

## API reference (watch ↔ server)

| Route | Auth | Body | Reply |
|---|---|---|---|
| `POST /v1/pair` | none (the code is the proof) | `{"code":"123456","name":"fr970"}` | `{"id":"d_…","secret":"<base64>"}` |
| `GET /v1/status` | signed | — | `{"f":["climate",…],"st":{…}}` |
| `POST /v1/commands` | signed | `{"p":"cmd=set_temp&t=21.5"}` | `202 {"job":"<32 hex>"}` |
| `GET /v1/jobs/{id}` | signed | — | `{"s":"queued/waking/sending/done/failed","e":"<code>","st":{…}}` |

**Signature headers:**
- `X-Device-Id`
- `X-Timestamp` (unix seconds)
- `X-Nonce` (32 lowercase hex)
- `X-Signature`

The signature is `base64(HMAC-SHA256(secret, canonical))`, where canonical is built in `server/internal/auth/auth.go` and `watch/source/Signer.mc`. A shared test vector keeps the two identical.

**Commands:** `refresh`, `lock`, `unlock`, `climate_on/off`, `set_temp t`, `defrost_on/off`, `seat_heat seat=d|p level=0..3`, `wheel_heat on=0|1`, `preset_warm t [s=0|1] [w=0|1]`, `preset_cool t`, `charge_port_open/close`, `charge_start/stop`, `charge_limit pct=50..100`, `sentry_on/off`.
