# Server build/test commands. Run `make help`.
LAMBDAS := api worker
GOFLAGS_LAMBDA := -tags lambda.norpc -trimpath -ldflags "-s -w -buildid="

.PHONY: help build test lint vuln check local admin attack

help:
	@echo "make build   - build Lambda zips into dist/ (for terraform apply)"
	@echo "make test    - unit tests (with race detector)"
	@echo "make check   - tests + linters (incl. gosec) + known-vulnerability scan"
	@echo "make local   - run a local server with a PRETEND car (for the watch simulator)"
	@echo "make admin   - build the admin tool to ./admin"
	@echo "make attack  - attack the LIVE server (security review step d)"

build:
	@for f in $(LAMBDAS); do \
		mkdir -p dist/$$f; \
		GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build $(GOFLAGS_LAMBDA) -o dist/$$f/bootstrap ./cmd/$$f || exit 1; \
		touch -t 200001010000 dist/$$f/bootstrap; \
		rm -f dist/$$f.zip; \
		(cd dist/$$f && zip -X -q ../$$f.zip bootstrap); \
		echo "built dist/$$f.zip"; \
	done

test:
	go test -race -count=1 ./...

lint:
	@test -z "$$(gofmt -l .)" || (gofmt -l . && echo "run: gofmt -w ." && exit 1)
	go vet ./...
	golangci-lint run ./...

vuln:
	go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ./...

check: test lint vuln

# Pretend-car server for the watch simulator (pairing code 123456, local only).
local:
	go run ./cmd/api -local -pair-code 123456

admin:
	go build -o admin ./cmd/admin

attack:
	go run ./cmd/attacktest
