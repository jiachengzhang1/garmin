# Setup guide

About an hour, mostly clicking. Do the steps in order. Each step ends with a ✅ check. Run commands from `~/Projects/garmin/tesla-remote` unless a step says otherwise.

> **Words used here**
> - **Terminal:** the Terminal app on your Mac.
> - **AWS project:** your AWS space. In the new AWS experience a project holds one AWS account; you manage it at [settings.aws.com](https://settings.aws.com/). Yours is in **us-east-2**.
> - **Domain:** a web address you own, like `example.com`. The app uses `car.<your domain>`.
> - **VIN:** your car's 17-character ID. It's in the Tesla app under *Software*, or on the windshield.

---

## 0. Accounts and tools

1. **Garmin SDK and developer key:** follow the [repo README](../../README.md) (one time for all Garmin projects).
2. **Sign in to AWS** (sign-ins last 12 hours and renew automatically for 90 days):

   ```bash
   aws login --profile garmin
   ```

   Confirm your Region in *AWS Settings → View all projects → Overview → Additional Info → Region*. It should say **us-east-2**.
3. **Domain:** buy a `.com` at [Cloudflare Registrar](https://dash.cloudflare.com/) (about $10.50/yr, at cost; free DNS).
   - Turn on two-step sign-in for your Cloudflare account.
   - Keep the domain locked (Cloudflare's default).
   - The domain stays at Cloudflare. Only `car.<your domain>` is handed to AWS in step 2.
4. **Tesla developer account:** <https://developer.tesla.com> → sign in with your Tesla account → *Create application*.
   - **Name:** anything, e.g. "My watch remote"
   - **Allowed origin:** `https://car.<your domain>`
   - **Redirect URI:** `http://localhost:8765/callback`
   - **Scopes:** *Vehicle information*, *Vehicle commands*, *Vehicle charging management*
   - **Billing:** add a payment method. Tesla gives a **$10/month credit**; normal personal use stays under it.
   - Note the **Client ID** (not secret) and the **Client Secret** (secret: you'll paste it once in step 3).

✅ `aws sts get-caller-identity --profile garmin` shows your project's account, and you have a Tesla Client ID and Client Secret.

## 1. Make the car key

```bash
cd server && go run ./cmd/admin keygen && cp public-key.pem ../infra/public-key.pem && cd ..
```

✅ `server/private-key.pem` (SECRET) and `infra/public-key.pem` (public) exist.

## 2. Create the AWS pieces

Terraform can't read `aws login` sessions directly, so these commands go through `scripts/with-aws.sh`. It hands Terraform short-lived credentials for that one command.

**Project-wide pieces** (once for all your apps; details in [docs/aws.md](../../docs/aws.md)):
- the Terraform state bucket
- the audit trail
- the $5 budget email

```bash
cd ~/Projects/garmin/platform/aws/bootstrap
../../../scripts/with-aws.sh terraform init
../../../scripts/with-aws.sh terraform apply
../../../scripts/with-aws.sh terraform output -raw backend_hcl > ../backend.hcl

cd ../account
cp terraform.tfvars.example terraform.tfvars && open -e terraform.tfvars   # your email
../../../scripts/with-aws.sh terraform init -backend-config=../backend.hcl
../../../scripts/with-aws.sh terraform apply
```

**This app.** Fill in your settings and connect Terraform to the shared state:

```bash
cd ~/Projects/garmin/tesla-remote/infra
cp terraform.tfvars.example terraform.tfvars
open -e terraform.tfvars        # domain (e.g. example.com), Tesla Client ID, VIN, email
../../scripts/with-aws.sh terraform init -backend-config=../../platform/aws/backend.hcl
cd ..
```

**Hand `car.<your domain>` to AWS** (once):

```bash
make dns
```

It creates a small DNS zone for `car.<your domain>` and prints 4 nameservers. In **Cloudflare → your domain → DNS → Records**, add 4 records, one per nameserver:

| Type | Name | Content | TTL |
|---|---|---|---|
| NS | `car` | the 1st nameserver printed (e.g. `ns-123.awsdns-45.com`) | Auto |
| NS | `car` | the 2nd | Auto |
| NS | `car` | the 3rd | Auto |
| NS | `car` | the 4th | Auto |

Leave everything else in Cloudflare as it is. Then run this until it says **OK** (usually a few minutes):

```bash
make dns-check
```

**Create everything else:**

```bash
make deploy
```

The deploy waits for AWS to issue the HTTPS certificate, which needs the NS records above. If it seems stuck at `aws_acm_certificate_validation`, re-check them.

If `apply` complains about *reserved concurrency*, set `reserved_concurrency = -1` in `terraform.tfvars` and run `make deploy` again. New accounts have a low limit, which AWS raises with use.

**Check your email** and click *Confirm subscription* from AWS. That's how unlock alerts and security alarms reach you.

✅ Opening `https://car.<your domain>/.well-known/appspecific/com.tesla.3p.public-key.pem` shows your **public** key.

## 3. Store the secrets in AWS (encrypted)

```bash
make admin ARGS="put-secrets -key private-key.pem"   # paste the Client Secret when asked (hidden)
```

Save `server/private-key.pem` in your password manager, then **delete it** from the folder:

```bash
rm server/private-key.pem
```

✅ The command printed "Stored in AWS Secrets Manager".

## 4. Connect Tesla

```bash
make admin ARGS=register     # tells Tesla about car.<your domain>
```

On your **phone**, open `https://tesla.com/_ak/car.<your domain>`. The Tesla app asks you to approve the key. Do it **near the car**. The key then shows in the car under *Controls → Locks*.

```bash
make admin ARGS=login                    # browser opens; sign in to Tesla
make admin ARGS="test-command refresh"   # wakes the car and reads status
make admin ARGS="test-command lock"
```

✅ The car locks from your laptop, and `test-command refresh` printed your battery level.

## 5. Install and pair the watch

1. Build the app:

   ```bash
   make -C watch build
   ```

   Connect the watch by USB, then copy `watch/bin/TeslaRemote.prg` into the watch's `GARMIN/APPS` folder. (Or upload it as a private beta app on the Connect IQ store.)
2. Get a pairing code:

   ```bash
   make admin ARGS=pair
   ```

3. On your phone: *Garmin Connect → your watch → Connect IQ apps → Tesla Remote → Settings*.
   - **Server URL:** `https://car.<your domain>`
   - **Pairing code:** the 6 digits
   - Save
4. Open **Tesla Remote** on the watch. It pairs, buzzes once, and shows your car.

✅ The watch shows battery %, and "START to lock" locks the car. You get an email for the new pairing.

## 6. Security review, then turn on unlock

Run `make security` and follow [SECURITY.md](../SECURITY.md). When everything passes, set `features = "lock,unlock,climate,charging,sentry"` in `infra/terraform.tfvars` and run `make deploy`.

## Later

| To… | Run |
|---|---|
| Update the server | `make deploy` |
| Update the watch app | `make -C watch build`, then copy the `.prg` again |
| Check after any server change | `make security` |
| Fix "Not signed in to AWS" | `aws login --profile garmin` |
