#!/usr/bin/env bash
# Run the key edition (pretend car, test VIN) in the simulator as another watch:
#   tools/sim-device.sh instinct2
# Uses bin/devtest/ from tools/test-devices.sh (run that once first).
set -euo pipefail
cd "$(dirname "$0")/.."
SDK="$(sed "s:/*$::" "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
[[ -d /opt/homebrew/opt/openjdk@21/bin ]] && PATH="/opt/homebrew/opt/openjdk@21/bin:$PATH"
d="${1:?device id, e.g. instinct2}"
"$SDK/bin/monkeyc" -f bin/devtest/test.jungle -d "$d" -o "bin/devtest/$d-sim.prg" -y ../../.developer_key -l 3 -w
"$SDK/bin/monkeydo" "bin/devtest/$d-sim.prg" "$d"
