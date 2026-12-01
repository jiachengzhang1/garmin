#!/usr/bin/env bash
# The ONE test pipeline. GitHub Actions runs exactly these stages, so
# "passes on my Mac" means "passes in CI".
#
#   scripts/check.sh              everything
#   scripts/check.sh <stage>...   one or more of: secrets platform tesla-server tesla-infra tesla-watch
#   scripts/check.sh tesla-remote all tesla-remote stages
#
# Tools: go, golangci-lint, terraform, checkov, gitleaks (+ tflint optional,
# Connect IQ SDK optional: the watch stage is skipped with a note if missing).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Tools installed with `go install` (tflint) or `uv tool install` (checkov)
# live here. ~/.local/bin goes first so the pinned checkov (same as CI) wins
# over Homebrew's, which silently skips some rules.
[[ -d "$HOME/go/bin" ]] && PATH="$PATH:$HOME/go/bin"
[[ -d "$HOME/.local/bin" ]] && PATH="$HOME/.local/bin:$PATH"
cd "$ROOT"

failed=()
skipped=()

bold() { printf '\n\033[1m▶ %s\033[0m\n' "$*"; }
run() { # run <label> <command...>
  local label="$1"
  printf '  • %s ... ' "$label"
  shift
  local out
  if out="$("$@" 2>&1)"; then
    echo "ok"
  else
    echo "FAILED"
    local n
    n=$(printf '%s\n' "$out" | wc -l)
    if (( n > 50 )); then
      printf '%s\n' "$out" | head -20 | sed 's/^/      /'
      echo "      … ($((n - 40)) lines hidden) …"
      printf '%s\n' "$out" | tail -20 | sed 's/^/      /'
    else
      printf '%s\n' "$out" | sed 's/^/      /'
    fi
    failed+=("$CURRENT: $label")
  fi
}
need() { command -v "$1" >/dev/null 2>&1; }

stage_secrets() {
  CURRENT=secrets; bold "Secret scan (gitleaks)"
  if need gitleaks; then
    run "working folder" gitleaks dir . --no-banner --redact
    if git rev-parse --verify HEAD >/dev/null 2>&1; then
      run "git history" gitleaks git . --no-banner --redact
    fi
  else
    skipped+=("gitleaks not installed")
  fi
}

tf_checks() { # tf_checks <dir>
  local d="$1"
  run "terraform fmt ($d)" terraform fmt -check -recursive "$d"
  # Own scratch .terraform dir: once a stack is deployed, its real .terraform
  # points at the S3 state, and an offline check must not need AWS sign-in.
  run "terraform validate ($d)" bash -c "export TF_DATA_DIR=\$(mktemp -d) && trap 'rm -rf \"\$TF_DATA_DIR\"' EXIT && cd '$d' && terraform init -backend=false -input=false >/dev/null && terraform validate -no-color"
}

stage_platform() {
  CURRENT=platform; bold "Platform: shared AWS (platform/aws)"
  tf_checks platform/aws/bootstrap
  tf_checks platform/aws/account
  if need checkov; then
    run "checkov" checkov -d platform/aws --compact --quiet --framework terraform --config-file platform/aws/.checkov.yml
  fi
}

stage_tesla_server() {
  CURRENT=tesla-server; bold "Tesla Remote: server (Go)"
  local s=tesla-remote/server
  run "gofmt" bash -c "test -z \"\$(cd $s && gofmt -l .)\""
  run "go vet" bash -c "cd $s && go vet ./..."
  run "unit tests (race detector)" bash -c "cd $s && go test -race -count=1 ./..."
  if need golangci-lint; then
    run "golangci-lint (incl. gosec)" bash -c "cd $s && golangci-lint run ./..."
  else
    skipped+=("golangci-lint not installed")
  fi
  run "govulncheck (known vulnerabilities)" bash -c "cd $s && for i in 1 2; do out=\$(go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ./... 2>&1) && { echo \"\$out\"; exit 0; }; echo \"\$out\" | grep -q 'Vulnerability #' && { echo \"\$out\"; exit 1; }; echo 'govulncheck crashed (not a finding); retrying once' >&2; sleep 5; done; echo \"\$out\"; exit 1"
  run "build Lambda zips" make -s -C $s build
}

stage_tesla_infra() {
  CURRENT=tesla-infra; bold "Tesla Remote: infrastructure (Terraform)"
  tf_checks tesla-remote/infra
  if need tflint; then
    run "tflint" bash -c "cd tesla-remote/infra && tflint --init >/dev/null && tflint --recursive"
  else
    skipped+=("tflint not installed (runs in CI)")
  fi
  if need checkov; then
    run "checkov (risky cloud settings)" checkov -d tesla-remote/infra --compact --quiet --framework terraform --config-file tesla-remote/infra/.checkov.yml
  else
    skipped+=("checkov not installed")
  fi
}

stage_tesla_watch() {
  CURRENT=tesla-watch; bold "Tesla Remote: watch app (Monkey C)"
  local cfg="$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg"
  if [[ ! -f "$cfg" ]]; then
    skipped+=("watch build/tests: Connect IQ SDK not installed (see README)")
    echo "  • skipped: Connect IQ SDK not installed"
    return
  fi
  if [[ ! -f .developer_key ]]; then
    skipped+=("watch build/tests: no .developer_key (run: make devkey)")
    echo "  • skipped: no .developer_key"
    return
  fi
  run "build, strict type check (-l 3)" make -s -C tesla-remote/watch build
  run "key edition build (no internet permission)" make -s -C tesla-remote/watch key
  run "unit tests (simulator must be open)" make -s -C tesla-remote/watch test
}

stages=("$@")
if [[ ${#stages[@]} -eq 0 || "${stages[0]}" == "all" ]]; then
  stages=(secrets platform tesla-server tesla-infra tesla-watch)
elif [[ "${stages[0]}" == "tesla-remote" ]]; then
  stages=(tesla-server tesla-infra tesla-watch)
fi

for s in "${stages[@]}"; do
  case "$s" in
    secrets) stage_secrets ;;
    platform) stage_platform ;;
    tesla-server) stage_tesla_server ;;
    tesla-infra) stage_tesla_infra ;;
    tesla-watch) stage_tesla_watch ;;
    *) echo "unknown stage: $s" >&2; exit 2 ;;
  esac
done

echo
for s in "${skipped[@]+"${skipped[@]}"}"; do echo "  ⚠ skipped: $s"; done
if [[ ${#failed[@]} -gt 0 ]]; then
  printf '\n\033[31m✗ %d check(s) failed:\033[0m\n' "${#failed[@]}"
  printf '   - %s\n' "${failed[@]}"
  exit 1
fi
printf '\033[32m✓ All checks passed.\033[0m\n'
