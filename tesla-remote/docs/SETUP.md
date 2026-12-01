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
   - Your domain and its DNS stay at Cloudflare. In step 2 you add 2 records so `car.<your domain>` reaches AWS.
   - Recommended: *Cloudflare → your domain → DNS → Settings → DNSSEC → Enable* (free, protects your DNS from tampering).
4. **Tesla account:** sign in once at <https://developer.tesla.com> to check you can. Don't create the app yet: Tesla checks that `https://car.<your domain>` already works, so the app is created in step 2b, right after AWS is up.

✅ `aws sts get-caller-identity --profile garmin` shows your project's account.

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
open -e terraform.tfvars        # domain (e.g. example.com), VIN, email; tesla_client_id = "pending" for now
../../scripts/with-aws.sh terraform init -backend-config=../../platform/aws/backend.hcl
cd ..
```

**Connect `car.<your domain>` (2 records in Cloudflare, once).**

First, ask AWS for the HTTPS certificate:

```bash
make dns
```

It prints **record 1**. Add it in **Cloudflare → your domain → DNS → Records → Add record**:

| Type | Name | Target | Proxy status |
|---|---|---|---|
| CNAME | the long `_abc123….car` name printed | the `….acm-validations.aws` value printed | **DNS only** (grey cloud) |

Keep this record forever; AWS uses it to renew the certificate automatically.

Then create everything else:

```bash
make deploy
```

It waits until AWS issues the certificate (usually a few minutes), then prints **record 2**:

| Type | Name | Target | Proxy status |
|---|---|---|---|
| CNAME | `car` | the `d-….execute-api.us-east-2.amazonaws.com` value printed | **DNS only** (grey cloud) |

> **Must be "DNS only" (grey cloud).** With Cloudflare's proxy (orange cloud) on, Cloudflare would sit in the middle of your car traffic and the HTTPS certificate wouldn't match.

Check both:

```bash
make dns-check     # want: certificate ISSUED, car record OK
```

If `make deploy` seems stuck at `aws_acm_certificate_validation`, re-check record 1. If `apply` complains about *reserved concurrency*, set `reserved_concurrency = -1` in `terraform.tfvars` and run `make deploy` again. New accounts have a low limit, which AWS raises with use.

**Check your email** and click *Confirm subscription* from AWS. That's how unlock alerts and security alarms reach you.

✅ `make dns-check` shows both OK, and opening `https://car.<your domain>/.well-known/appspecific/com.tesla.3p.public-key.pem` shows your **public** key.

## 2b. Publish the key page, then create the Tesla app

Tesla reads your car key's **public** half from a web page. Its dashboard refuses AWS (Amazon) certificates, so that page lives on **Cloudflare Pages** (free, certificate Tesla accepts) at `https://key.<your domain>`. The watch keeps talking to `car.<your domain>` on AWS; nothing else changes.

1. Build the upload (it holds the public key and nothing else):

   ```bash
   make keypage          # → dist/keypage.zip
   ```

2. **Cloudflare → Workers & Pages → Create → Pages → Upload assets.**
   - Project name: anything without "tesla" or Tesla product words, e.g. `carkey`
   - Upload `dist/keypage.zip` → **Deploy**
   - Then **Custom domains → Set up a custom domain →** `key.<your domain>` → Activate. Cloudflare adds the DNS record itself.
     (On a Worker-type project: *Settings → Domains & Routes → Add → Custom domain*.)

   > **Does your domain contain "tesla" or a Tesla product word like "cyber"** (e.g. `cyber…labs.com`)? Tesla's dashboard rejects those. Skip the custom domain and use the project's own address (`carkey.<account>.workers.dev` or `….pages.dev`) everywhere below, and set `key_domain = "carkey.<account>.workers.dev"` in `infra/terraform.tfvars`.

3. Check (a minute or two after activating):

   ```bash
   curl -s https://key.<your domain>/.well-known/appspecific/com.tesla.3p.public-key.pem
   ```

   It must print `-----BEGIN PUBLIC KEY-----` (never "PRIVATE").

4. **<https://developer.tesla.com> → Create application:**
   - **Name:** anything, e.g. "My watch remote"
   - **OAuth grant type:** *Authorization Code and Machine-to-Machine*
   - **Allowed origin:** `https://key.<your domain>`
   - **Redirect URI:** `http://localhost:8765/callback`
   - **Scopes:** *Vehicle information*, *Vehicle commands*, *Vehicle charging management*
   - **Billing:** add a payment method. Tesla gives a **$10/month credit**; normal personal use stays under it.
   - Note the **Client ID** (not secret) and the **Client Secret** (secret: you'll type it once in step 3).

   Still *"Domain is not valid"*?
   - No slash at the end: `https://key.<your domain>`, not `…com/`.
   - Wait 5 minutes and retry (Tesla may cache a failed check).
   - Use the project's own Cloudflare address instead (shown on the project page, e.g. `https://carkey.<account>.workers.dev` or `….pages.dev`); Tesla accepted that when it refused a `key.` address on a domain containing "cyber". Then set `key_domain = "carkey.<account>.workers.dev"` in `infra/terraform.tfvars` (no `https://`, no slash).
   - Last resort: ask Fleet API support to allow your domain.

5. Put the Client ID in `infra/terraform.tfvars` (replace `"pending"`), then:

   ```bash
   make deploy
   ```

> If you ever make a new car key, run `make keypage` and upload the zip again. `make admin ARGS=register` refuses to continue if the page doesn't serve exactly the key stored in AWS.

✅ The key page shows your public key, you have a Client ID and Client Secret, and `make deploy` finished.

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
make admin ARGS=register     # tells Tesla about your key page (key.<your domain> or key_domain)
make admin ARGS=check-keypage  # right before approving: the page must serve exactly your key
```

On your **phone**, open the `https://tesla.com/_ak/…` link that `register` prints. The Tesla app asks you to approve the key. Do it **near the car**. The key then shows in the car under *Controls → Locks* (named after your key page's address).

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
