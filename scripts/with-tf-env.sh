#!/usr/bin/env bash
# Run a command with a stack's settings (Terraform output "admin_env") loaded.
#   scripts/with-tf-env.sh <terraform dir> <command...>
# Used by `make admin` and `make security`. Run it inside scripts/with-aws.sh.
set -euo pipefail
dir="${1:?terraform dir}"
shift
eval "$(terraform -chdir="$dir" output -raw admin_env)"
exec "$@"
