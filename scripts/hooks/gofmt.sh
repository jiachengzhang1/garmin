#!/usr/bin/env bash
# Fails if any Go file in tesla-remote/server isn't gofmt-formatted.
set -euo pipefail
out="$(cd tesla-remote/server && gofmt -l .)"
if [[ -n "$out" ]]; then
  echo "$out"
  echo "Fix with: gofmt -w tesla-remote/server"
  exit 1
fi
