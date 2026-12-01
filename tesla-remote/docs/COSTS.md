# What it costs

**Budget: under $5/month. Expected: about $2.35/month, domain included.**

## Monthly estimate (one user, normal daily use)

| Item | $/month | Notes |
|---|---:|---|
| KMS key | 1.00 | One key encrypts everything. Requests stay inside the 20,000/month free tier. |
| Domain (.com at Cloudflare) | ~0.90 | About $10.50/year at cost. DNS is free at Cloudflare (no Route 53). Paid to Cloudflare, not AWS. |
| Secrets Manager | 0.40 | One secret (Tesla client secret + car key). |
| Lambda | 0 | Always-free tier: 1M requests/month. You'll use about 3,000. |
| API Gateway (HTTP API) | ~0.01 | $1 per million requests. |
| DynamoDB | ~0.01 | On-demand; a few thousand reads/writes. Storage is free (25 GB tier). |
| CloudWatch logs | ~0 | Well under 5 GB/month free. Watch debug uploads add a few KB per Bluetooth try (at most 30 uploads/hour). |
| CloudWatch alarms (6) + dashboard (1) | 0 | 10 alarms and 3 dashboards are free. |
| SNS email alerts | 0 | 1,000 emails/month free. |
| CloudTrail, Budgets | ~0.01 | First trail is free; 2 budgets are free. |
| **AWS total** | **~1.45** | |
| **Tesla Fleet API** | **0** | Covered by Tesla's $10/month credit (see below). |
| **Everything** | **~2.35** | |

### Tesla API: why it stays free

Tesla's rates:
- $1 per 1,000 commands
- $1 per 500 data reads
- $1 per 50 wake-ups
- a $10/month credit

| Action | Tesla cost |
|---|---:|
| Open the app (status, cached at most once a minute) | ~$0.002 |
| One command on a sleeping car (wake + about 10 state checks + command + one read) | ~$0.045 |
| One command on an awake car | ~$0.004 |

Example: 5 app opens and 4 commands a day, every day, comes to about **$5.70/month**. That's inside the $10 credit, so you pay $0. The server also caps commands at 40 an hour.

## Guardrails against surprise bills

- **Account budget email** at 50% and 80% of $5 (forecast) and at 100% (actual). Set in `platform/aws/account`.
- **Edge throttling:** about 2 requests a second reach the code (AWS applies the limit approximately; short bursts can get through).
- **Lambda run limit:** at most 2 copies at once.
- **In-memory cache of the decrypted watch secret:** a flood of requests can't run up KMS charges.
- **Tesla calls cached:** status asks Tesla at most once a minute.

## Ways to spend even less

| Change | Saves |
|---|---:|
| Use a domain you already own (any subdomain works) | ~$0.90 |
| Store the secret in SSM Parameter Store instead of Secrets Manager | $0.40 |

Both are optional; the current setup is already under budget.

> **Your project is on AWS's Free plan with $100 of credits until 30 May 2027.** At about $1.50/month for AWS, the credits cover all of it (the domain may be billed separately). Check what's left: `aws freetier get-account-plan-state --profile garmin --region us-east-1`.
