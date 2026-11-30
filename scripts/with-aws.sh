#!/usr/bin/env bash
# Run a command with your AWS sign-in (the `garmin` profile by default).
#   scripts/with-aws.sh terraform apply
#   AWS_PROFILE=other scripts/with-aws.sh terraform plan
#
# Why: `aws login` sessions work in the AWS CLI, but some tools (Terraform,
# older SDKs) can't read them yet. This hands them short-lived credentials
# for this one command only; nothing is written to disk.
set -euo pipefail
# Prefer the user-installed AWS CLI: an older one in /usr/local/bin has no `aws login`.
export PATH="$HOME/.local/bin:$PATH"
profile="${AWS_PROFILE:-garmin}"
if ! creds="$(aws configure export-credentials --profile "$profile" --format env 2>/dev/null)"; then
  echo "Not signed in to AWS profile '$profile'. Run: aws login --profile $profile" >&2
  exit 1
fi
eval "$creds"
export AWS_REGION="${AWS_REGION:-$(aws configure get region --profile "$profile")}"
unset AWS_PROFILE # use the exported credentials, not the profile
exec "$@"
