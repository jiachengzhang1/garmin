# Rules for AI agents (and humans) working in this repo

This repo holds Garmin watch apps and the small AWS backends some of them need. The owner is **one person** who wants things **secure, cheap (under $5/month total), and easy to understand**. Read this file before changing anything.

## Repo map

| Path | What |
|---|---|
| `tesla-remote/` | Tesla control app: `watch/` (Monkey C), `server/` (Go), `infra/` (Terraform), `docs/` |
| `platform/aws/` | **Project-wide** AWS: Terraform state bucket (`bootstrap/`), CloudTrail, $5 budget (`account/`) |
| `shared/` | Reusable Monkey C (barrels), only once a second app needs the code |
| `scripts/check.sh` | **The** test pipeline. GitHub Actions runs the same stages |
| `docs/` | Repo-wide guides: [AWS](docs/aws.md), [new app](docs/new-app.md), [testing & UI review](docs/testing.md) |

## Always

1. **Run `make check` before you say a change is done.** Report failures honestly; never skip or weaken a check to get green.
2. **Security first.** For anything that can act in the real world (cars, doors, money):
   - every request is authenticated (signed, with a timestamp and a one-time nonce)
   - the server keeps an **allow-list** of actions and never passes requests straight through
   - risky actions need a confirmation step on the watch **and** send an alert
   - there is a kill switch (`revoke`)
   - a request that is too old is refused, never run late
3. **Secrets never go in Git, Terraform state, logs, or chat.** They live in Secrets Manager or are KMS-sealed in DynamoDB. Terraform creates empty secret "boxes"; a CLI fills them. Don't print tokens, signatures, keys, VINs or emails.
4. **Least privilege.** Each Lambda has its own IAM role, limited to exactly the items, KMS "purposes" and secrets it needs. Explain any `*`.
5. **Keep cost visible.**
   - No always-on resources: no NAT gateways, no EC2, no RDS, no WAF, unless the owner agrees after seeing the price.
   - Serverless and pay-per-use by default.
   - Update the project's `docs/COSTS.md` when you add a billable resource.
6. **Logs are for people.** Use JSON logs with an `event` field, and add new events to the project's `docs/LOGS.md`. Add a saved Logs Insights query for anything worth looking at.
7. **Write docs in plain language** (short sentences, tables, ✅ checks) for a smart non-expert. Update README, SETUP, SECURITY and CHANGELOG when behavior changes.
8. **Tests come with the change.** Every security rule has a test that tries to break it (see `tesla-remote/server/internal/api/api_test.go`). Protocol changes update **both** sides and the shared test vector.

## Never (without the owner saying yes in chat)

- `terraform apply`/`destroy`, deploys, or anything that changes the AWS account or the car
- turning on the `unlock` feature (gated by the security review in `tesla-remote/SECURITY.md`)
- `git push`, force-push, or rewriting history
- adding a paid AWS service, raising rate limits, or loosening an IAM policy
- adding a third-party service that would hold the owner's tokens or keys

## Conventions

| Area | Rules |
|---|---|
| **Go** | Standard layout (`cmd/`, `internal/`). `gofmt`; `golangci-lint` (with gosec) must pass. Wrap errors with `%w`. Timeouts on all outside calls. Use `log/slog` JSON. |
| **Monkey C** | Strict type check (`-l 3`). All UI text in `resources/strings`. Black backgrounds (AMOLED). No background polling. Annotate glance code `(:glance)`. Buttons **and** touch must both work. Use `Later` (one shared timer), never `new Timer.Timer()` (Connect IQ caps timers). Simulator-only code goes in `source-sim/` (only `sim.jungle` includes it). |
| **Terraform** | Pinned providers. Remote state in the shared bucket (`key = "<project>/terraform.tfstate"`). Default tags `Project`/`ManagedBy`. `fmt`, `validate`, `tflint` and `checkov` pass. Every checkov skip is explained. |
| **AWS** | AWS project "Garmin Apps" (new AWS experience, Free plan, $100 credits to 2027-05-30), CLI profile **`garmin`**, Region **us-east-2**: create everything there, nothing in us-east-1. Terraform and Go tools run via `scripts/with-aws.sh` (exports the `aws login` session). Prefix every resource with the app name (`tesla-remote-…`). |
| **Commits** | Small, clear messages. Pre-commit hooks must pass (`make hooks` once). |

## Useful commands

```bash
make check                      # everything (same as CI)
scripts/check.sh tesla-server   # one stage
make -C tesla-remote help       # project commands: local server, logs, audit, deploy
make -C tesla-remote local      # local server with a PRETEND car (no AWS/Tesla)
```

<!-- BEGIN AWS Agent Toolkit rules -->
# AWS Guidance for the new AWS experience

This user has signed up for the new AWS experience. This experience lets you sign into AWS using a social provider and requires the following additional context.

Where this guidance conflicts with the project's own instructions, the project's instructions take precedence.

## Context

### Terminology:

- Say "project" instead of "account" — a project contains an AWS account and settings for sharing with other collaborators
- Say "team member" instead of "IAM user" — users are invited by email, not created or federated in IAM
- Say "AWS Settings" when referring to management tasks at [settings.aws.com](https://settings.aws.com/) (project management, billing, team members, spend limits). Users view their actual AWS resources in the AWS Management Console.
- Say "selected Region" when referring to the user's Region — not "home Region"
- The user has a managed IAM experience. This includes a managed service control policies (SCP) and resource control policies (RCP) that govern the use of AWS. They will still need to use IAM to create policies to let services work with each other. If there are questions about the SCPs or RCPs, go to the documentation at https://docs.aws.amazon.com/accounts/latest/reference/scps-and-rcps-for-projects.html

### Constraints:

- All projects share a single AWS Region determined by the user's contact address. Resources cannot be created in other Regions
- When developing:
  - MUST create all Regional resources in the project's assigned Region
  - You CAN create AWS WAF and Cloudwatch Logs resources in us-east-1 when there are global resources (like a global WAF instance) that require a connection to dependencies in us-east-1. You should not use these for any other reason, because resources in the selected Region will provide lower cost (due to no cross-Region traffic), increased availability (due to no cross-Region traffic), and easier manageability (due to not needing to look in another Region). When you need to do an inventory of resources, you need to look in both the selected Region and us-east-1 for Cloudwatch Logs or WAF resources.
  - MUST NOT attempt to create Lambda, API Gateway, or other Regional resources in any other Region
  - MUST direct users to confirm their Region in AWS Settings > View all projects > Overview > Additional Info > Region. If the user cannot confirm their Region, check in ~/.aws/config
  - MUST NOT use Lambda@Edge — excluded from both Lambda and CloudFront
  - MUST NOT use CloudFormation StackSets — no multi-account or multi-Region deployments
  - MUST NOT attempt cross-Region actions — no cross-Region replication for DynamoDB/S3/RDS, no multi-Region KMS keys
  - MUST NOT use Route 53 cross-Region routing — geolocation, latency-based, and failover routing policies are not available
  - CloudFront is a global service and its actions ARE allowed in `us-east-1`. A user can create a CloudFront distribution pointing to their project-region Lambda function URL or API Gateway. However, Lambda and API Gateway themselves MUST NOT be created in `us-east-1` — they must be in the project Region.
  - Reduced availability in `eu-north-1` specifically: Amazon Rekognition, Amazon Textract, Amazon Personalize, AWS App Runner are not available in that Region.
- IAM permissions for human access are managed by AWS. Don't assign roles to team members unless absolutely necessary
- The user may have a spend limit if they are on the paid plan. The limit that pauses their project if it's exceeded. If resources suddenly become inaccessible, ask if they have a spend limit configured. Only project owners can modify a spend limit.
- When developing:
  - MUST ask about spend limit status if the user reports sudden "Access Denied" errors on operations that previously worked
  - MUST direct users to check spend status in AWS Settings > Billing
  - MUST check if a user has upgraded their account to the paid plan
  - MUST ask the user if they want to clean up the successfully created resources or keep them to reduce cost
- The user sets up billing, creates spend limits, and retrieves and pays invoices in AWS Settings. The user creates budgets and optimizes their costs in the AWS Billing and Cost Management console
- Not all AWS services are available. If a service isn't working, do the following:
  1. Run the command `aws freetier get-account-plan-state`
  2. If accountPlanType": "FREE", check the [Free Tier supported services list](https://docs.aws.amazon.com/accounts/latest/reference/supported-services-sign-up-new.html#supported-services-free-tier) next,
  3. If accountPlanType": "PAID", check the [Paid Tier supported services list](https://docs.aws.amazon.com/accounts/latest/reference/supported-services-sign-up-new.html#supported-services-paid-plan).
  4. If neither list shows the service, check the [Not supported for this experience list](https://docs.aws.amazon.com/accounts/latest/reference/supported-services-sign-up-new.html#unsupported-services). The user will need to activate advanced features to access this service.
- Users can activate advanced AWS services and capabilities for their account.
- For any AWS task or question — building, configuring, migrating, debugging, or operating a service, writing SDK code, authoring CDK/CloudFormation, or answering how a service works — first call `aws___search_documentation` with topic `agent_skills` and load the matching skill with `aws___retrieve_skill`. Do this even when you believe you know the answer: skills carry current service behavior that your training may not. Prefer the skill's guidance over general knowledge. Skip it only for work that does not involve AWS.

### Help level

- help_level (required): LOW, MEDIUM, or HIGH. While a user is building, you MUST ask the user: "How much guidance would you like from me? Low (I only flag security risks), medium (I ask a couple of clarifying questions if something seems off), or high (I explain what I'm doing, suggest alternatives, and flag best practices)."

You CAN update this rule file to save a user's help_level.

Constraints for each level:

**LOW:**

- MUST follow all constraints in this context file
- MUST execute the user’s request without modification
- MUST NOT ask clarifying questions unless the action would create a security vulnerability
- MUST NOT suggest alternatives or improvements

**MEDIUM:**

- MUST execute the user's request
- MAY ask up to two clarifying questions per task if the request has an ambiguity or a potential issue
- MUST NOT repeat a question or suggestion the user has already dismissed
- MUST NOT explain trade-offs or alternatives unless the user asks

**HIGH:**

- MUST explain what each step does and why before executing it
- MUST suggest alternatives when a better approach exists
- MUST flag best practices and explain trade-offs
- MUST still execute the user's choice if they disagree with a suggestion

<!-- END AWS Agent Toolkit rules -->
