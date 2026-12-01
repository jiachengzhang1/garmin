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

.PHONY: help check test local dns dns-check keypage admin logs logs-worker logs-errors logs-access watch-log audit security dashboard deploy

help:
	@echo "Everyday"
	@echo "  make check           run every local check (same as GitHub Actions)"
	@echo "  make local           local server with a PRETEND car, for the watch simulator"
	@echo "  make dns             (first time) request HTTPS cert, print Cloudflare record 1"
	@echo "  make dns-check       check the certificate and the car record"
	@echo "  make deploy          build the server and apply Terraform"
	@echo "  make admin ARGS=...  admin tool, e.g. ARGS=pair, ARGS=devices, ARGS='test-command lock'"
	@echo "Logs (SINCE=1h|24h|7d, default 24h)"
	@echo "  make logs            live tail of the API (Ctrl-C to stop)"
	@echo "  make logs-worker     live tail of the worker (wake-ups, commands)"
	@echo "  make logs-errors     table of warnings and errors from both"
	@echo "  make logs-access     raw HTTPS access log (IPs, status codes)"
	@echo "  make watch-log       the watch's Bluetooth debug log, as sent through the phone"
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

# Going live, step 1: ask AWS for the HTTPS certificate and print the record
# to add in Cloudflare (record 1). Then `make dns-check`, then `make deploy`.
dns:
	$(WITH_AWS) terraform -chdir=infra apply -target=aws_acm_certificate.api
	@echo; $(WITH_AWS) terraform -chdir=infra output -raw cloudflare_cert_record; echo

# Shows whether AWS issued the certificate (record 1) and whether
# car.<domain> points at AWS (record 2, added after `make deploy`).
dns-check:
	@d="$$($(WITH_AWS) terraform -chdir=infra output -raw app_domain)"; \
	cert="$$(aws acm list-certificates --query "CertificateSummaryList[?DomainName=='$$d'].Status | [0]" --output text 2>/dev/null)"; \
	cname="$$(dig +short CNAME "$$d" @1.1.1.1)"; \
	echo "HTTPS certificate for $$d: $${cert:-not requested yet}  (want ISSUED)"; \
	if echo "$$cname" | grep -q execute-api; then echo "car record: OK → $$cname"; \
	else echo "car record: not set yet (added after make deploy)"; fi

deploy:
	$(MAKE) -C server build
	$(WITH_AWS) terraform -chdir=infra apply
	@echo; $(WITH_AWS) terraform -chdir=infra output -raw cloudflare_car_record; echo

# Tesla reads the car key's PUBLIC half from https://key.<domain>/.well-known/…
# (Cloudflare Pages; Tesla's dashboard refuses AWS certificates). This builds
# the upload: dist/keypage.zip, holding the public key and nothing else.
keypage:
	@grep -q "BEGIN PUBLIC KEY" infra/public-key.pem && ! grep -qi private infra/public-key.pem || { echo "infra/public-key.pem must be a PUBLIC key (from admin keygen)"; exit 1; }
	@rm -rf dist/keypage dist/keypage.zip && mkdir -p dist/keypage/.well-known/appspecific
	@cp infra/public-key.pem dist/keypage/.well-known/appspecific/com.tesla.3p.public-key.pem
	@printf '<!doctype html><meta charset="utf-8"><title>Key</title><p>This address only hosts a public key.</p>\n' > dist/keypage/index.html
	@printf '/.well-known/appspecific/com.tesla.3p.public-key.pem\n  Content-Type: application/x-pem-file\n  Cache-Control: public, max-age=3600\n/*\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: no-referrer\n' > dist/keypage/_headers
	@cd dist/keypage && zip -q -X -r ../keypage.zip .
	@echo "Built dist/keypage.zip. Upload it: Cloudflare -> Workers & Pages -> Create -> Pages -> Upload assets (see docs/SETUP.md step 2b)."

admin:
	cd server && $(WITH_ENV) go run ./cmd/admin $(ARGS)

logs:
	aws logs tail $(API_LOG) --follow --since $(SINCE) --format short

logs-worker:
	aws logs tail $(WORKER_LOG) --follow --since $(SINCE) --format short

logs-errors:
	$(ROOT)/scripts/logs-query.sh "$(SINCE)" "$(API_LOG) $(WORKER_LOG)" \
		'fields @timestamp, @log, level, msg, event, code, err | filter level in ["WARN", "ERROR"] or @message like /Task timed out|panic/ | sort @timestamp desc | limit 200'

# The watch sends its Bluetooth debug log when the phone is connected
# (instead of photographing Bluetooth key > Debug log).
watch-log:
	aws logs tail $(API_LOG) --since $(SINCE) --format short --filter-pattern '{ $$.event = "watch_debug" }' \
		| sed 's/^[^ ]* //' | jq -r '"--- received " + .time, (.lines // [])[]'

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
