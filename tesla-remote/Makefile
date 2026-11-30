# Tesla Remote: one place for everyday commands. Run `make help`.
# AWS commands use your `garmin` profile. Sign in first: aws login --profile garmin
SHELL := /bin/bash
export AWS_PROFILE ?= garmin
ROOT := $(abspath ..)
WITH_AWS := $(ROOT)/scripts/with-aws.sh
# Runs a command with the server's settings loaded from Terraform outputs.
WITH_ENV := $(WITH_AWS) $(ROOT)/scripts/with-tf-env.sh $(CURDIR)/infra
API_LOG := /aws/lambda/tesla-remote-api
WORKER_LOG := /aws/lambda/tesla-remote-worker
ACCESS_LOG := /aws/apigateway/tesla-remote
SINCE ?= 24h

.PHONY: help check test local dns dns-check admin logs logs-worker logs-errors logs-access audit security dashboard deploy

help:
	@echo "Everyday"
	@echo "  make check           run every local check (same as GitHub Actions)"
	@echo "  make local           local server with a PRETEND car, for the watch simulator"
	@echo "  make dns             (first time) create car.<domain> zone, print Cloudflare NS records"
	@echo "  make dns-check       check Cloudflare hands car.<domain> to AWS"
	@echo "  make deploy          build the server and apply Terraform"
	@echo "  make admin ARGS=...  admin tool, e.g. ARGS=pair, ARGS=devices, ARGS='test-command lock'"
	@echo "Logs (SINCE=1h|24h|7d, default 24h)"
	@echo "  make logs            live tail of the API (Ctrl-C to stop)"
	@echo "  make logs-worker     live tail of the worker (wake-ups, commands)"
	@echo "  make logs-errors     table of warnings and errors from both"
	@echo "  make logs-access     raw HTTPS access log (IPs, status codes)"
	@echo "  make audit           table of every command and security event"
	@echo "  make dashboard       open the CloudWatch dashboard in your browser"
	@echo "Security"
	@echo "  make security        scanners + attack test against the live server"

check:
	$(ROOT)/scripts/check.sh tesla-remote

test:
	$(MAKE) -C server test

local:
	$(MAKE) -C server local

# Step 1 of going live: create the DNS zone for car.<domain> and print the
# 4 NS records to add in Cloudflare. Then `make dns-check` until it says OK.
dns:
	$(WITH_AWS) terraform -chdir=infra apply -target=aws_route53_zone.app
	@$(WITH_AWS) terraform -chdir=infra output -raw cloudflare_ns_records; echo

dns-check:
	@d="$$($(WITH_AWS) terraform -chdir=infra output -raw app_domain)"; \
	got="$$(dig +short NS "$$d" @1.1.1.1 | sort)"; \
	if [[ -n "$$got" ]] && echo "$$got" | grep -q awsdns; then echo "OK: $$d is handed to AWS:"; echo "$$got"; \
	else echo "Not yet: $$d has no AWS nameservers (DNS changes can take a few minutes)."; fi

deploy:
	$(MAKE) -C server build
	$(WITH_AWS) terraform -chdir=infra apply

admin:
	cd server && $(WITH_ENV) go run ./cmd/admin $(ARGS)

logs:
	aws logs tail $(API_LOG) --follow --since $(SINCE) --format short

logs-worker:
	aws logs tail $(WORKER_LOG) --follow --since $(SINCE) --format short

logs-errors:
	$(ROOT)/scripts/logs-query.sh "$(SINCE)" "$(API_LOG) $(WORKER_LOG)" \
		'fields @timestamp, @log, level, msg, event, code, err | filter level in ["WARN", "ERROR"] or @message like /Task timed out|panic/ | sort @timestamp desc | limit 200'

logs-access:
	aws logs tail $(ACCESS_LOG) --since $(SINCE) --format short

audit:
	$(ROOT)/scripts/logs-query.sh "$(SINCE)" "$(API_LOG) $(WORKER_LOG)" \
		'fields @timestamp, event, cmd, code, reason, device, ip | filter ispresent(event) and event != "token_refreshed" | sort @timestamp desc | limit 200'

dashboard:
	open "$$($(WITH_AWS) terraform -chdir=infra output -raw dashboard_url)"

security:
	$(ROOT)/scripts/check.sh tesla-remote
	cd server && $(WITH_ENV) go run ./cmd/attacktest
