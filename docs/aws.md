# AWS: one project, many apps

Your AWS **project** "Garmin Apps" (new AWS experience, Free plan) can safely host this app and future ones. Each app gets its own Terraform stack; the project-wide safety net is set up once.

| Fact | Value |
|---|---|
| CLI profile | `garmin`. Sign in with `aws login --profile garmin` (lasts 12 h, renews for 90 days) |
| Region | **us-east-2**. Every resource goes here; the project's rules block other Regions |
| Plan | **Staying on the Free plan** (decided 2026-11-30). $100 credits. Check with `aws freetier get-account-plan-state --profile garmin --region us-east-1` |
| ⏰ Upgrade deadline | **Upgrade to Paid in AWS Settings → Billing before 2027-05-30**, when the Free plan ends and the project stops. Unused credits carry over until ~2027-11-30. Never upgrade by joining an AWS Organization or Control Tower: that wipes the credits. Set a spend limit when upgrading. |
| Manage project, billing, spend limit, team members | [AWS Settings](https://settings.aws.com/) (name changes are only possible there, not via CLI) |

```
platform/aws/
  bootstrap/   ONE S3 bucket that stores every stack's Terraform state (encrypted, versioned, private)
  account/     project-wide: CloudTrail (audit trail, us-east-2), $5 budget
<project>/infra/   each project's own stack, state key "<project>/terraform.tfstate"
```

## First-time setup (once)

Terraform can't read `aws login` sessions directly, so run it through `scripts/with-aws.sh`, which exports short-lived credentials for one command.

```bash
aws login --profile garmin
cd platform/aws/bootstrap
../../../scripts/with-aws.sh terraform init
../../../scripts/with-aws.sh terraform apply
../../../scripts/with-aws.sh terraform output -raw backend_hcl > ../backend.hcl

cd ../account
cp terraform.tfvars.example terraform.tfvars    # your email, budget ($5)
../../../scripts/with-aws.sh terraform init -backend-config=../backend.hcl
../../../scripts/with-aws.sh terraform apply
```

## Rules of the new AWS experience (enforced by AWS)

- **One Region (us-east-2).** No Lambda/API Gateway elsewhere, no multi-Region or cross-Region features.
- **Not on the Free plan:** IAM Access Analyzer analyzers (policy validation works: `aws accessanalyzer validate-policy`), Lambda@Edge, Glacier storage classes, Spot/Reserved purchases.
- **Spend limit:** if set in AWS Settings and approached, AWS blocks creating or invoking things (Lambda, DynamoDB tables, API Gateway, KMS keys…). Sudden "Access Denied" on things that worked before → check *AWS Settings → Billing*.
- **Blocked from the CLI:** account name, contact info, Region changes. Use AWS Settings.

The full AWS rules are in [CLAUDE.md](../CLAUDE.md) (AWS Agent Toolkit section).

## Adding a new app's AWS stack

1. Create `<project>/infra/` and copy `versions.tf` from `tesla-remote/infra`. Change the state `key` to `<project>/terraform.tfstate` and the `Project` tag.
2. Initialize against the shared state bucket:

   ```bash
   ../../scripts/with-aws.sh terraform init -backend-config=../../platform/aws/backend.hcl
   ```

3. Reuse `tesla-remote/infra/modules/lambda_function`. It gives a Go Lambda with its own role and an encrypted log group. (Copy it, or move it to `platform/aws/modules/` once two projects use it.)
4. Give the project its own KMS key and alert topic. Don't share secrets between projects.
5. Add a stage for it to `scripts/check.sh` and `.github/workflows/ci.yml`.
6. Add a `docs/COSTS.md` and check the account still fits the $5 budget.

## Cost rules of thumb

| Usually ~free | Costs money even when idle |
|---|---|
| Lambda, API Gateway HTTP API, DynamoDB on-demand, CloudWatch (small), SNS email | KMS key $1/mo each, Secrets Manager $0.40/secret, Route 53 zone $0.50, **NAT gateway ~$32/mo**, **WAF ~$5+/mo**, RDS/EC2 (always-on) |

Ask before adding anything in the right-hand column.

## Logs (all projects)

- Lambda logs go to `/aws/lambda/<function>`: JSON lines with an `event` field, KMS-encrypted, kept 1 year.
- Each project has a CloudWatch dashboard, saved Logs Insights queries, and `make logs` / `make audit` shortcuts. See [tesla-remote/docs/LOGS.md](../tesla-remote/docs/LOGS.md).
- **Project-level** "who changed what": *CloudTrail → Event history* in us-east-2 (90 days, free). The trail in S3 keeps a year.
