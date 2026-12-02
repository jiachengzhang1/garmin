#!/usr/bin/env bash
# Key edition on many watches: build it for each one (strict types), then run
# its unit tests in each watch's simulator profile (incl. a full pretend-car
# lock/unlock within that watch's memory limit).
#
#   tools/test-devices.sh               all watches in the SDK on Connect IQ 3.1+
#   tools/test-devices.sh fr965 venu3   just these
#   BUILD_ONLY=1 tools/test-devices.sh  skip the simulator runs
#
# Writes bin/devtest/results.tsv: device, build, tests, memory note.
# Needs the Connect IQ SDK, its device profiles, and the simulator open.
set -uo pipefail
cd "$(dirname "$0")/.."

SDK="$(sed "s:/*$::" "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
DEVICES_DIR="$HOME/Library/Application Support/Garmin/ConnectIQ/Devices"
[[ -d /opt/homebrew/opt/openjdk@21/bin ]] && PATH="/opt/homebrew/opt/openjdk@21/bin:$PATH"
OUT=bin/devtest
mkdir -p "$OUT"

if [[ $# -gt 0 ]]; then
  devices=("$@")
else
  # Watches (not bike computers or handhelds) on Connect IQ 3.1+ (Bluetooth).
  devices=()
  while IFS= read -r line; do devices+=("$line"); done < <(python3 - "$DEVICES_DIR" <<'EOF'
import json, os, sys
d = sys.argv[1]
for dev in sorted(os.listdir(d)):
    p = os.path.join(d, dev, "compiler.json")
    if not os.path.exists(p) or dev.startswith(("edge", "etrex", "gpsmap", "montana")):
        continue
    j = json.load(open(p))
    ver = max((pn.get("connectIQVersion", "0") for pn in j.get("partNumbers", [])),
              key=lambda v: [int(x) for x in v.split(".")], default="0")
    major, minor = (int(x) for x in ver.split(".")[:2])
    mem = next((a["memoryLimit"] for a in j.get("appTypes", []) if a["type"] == "watchApp"), 0)
    # Bluetooth for apps: the device API list must have the module (some
    # Connect IQ 3.x watches lack it, e.g. fenix 5, FR935, Venu Sq without Music).
    # (No apostrophes in here: bash 3.2 misreads them inside this here-document.)
    api = os.path.join(d, dev, dev + ".api.debug.xml")
    ble = os.path.exists(api) and "Toybox_BluetoothLowEnergy" in open(api, errors="ignore").read()
    if (major > 3 or (major == 3 and minor >= 1)) and mem > 0 and ble:
        print(dev)
EOF
)
fi

if [[ ${#devices[@]} -eq 0 ]]; then
  echo "no devices found (SDK device profiles missing?)" >&2
  exit 1
fi

# A manifest listing every device under test (minApiLevel 3.1.0), and
# jungles for the release build and the simulator test build.
products=""
for d in "${devices[@]}"; do products+="            <iq:product id=\"$d\"/>"$'\n'; done
python3 - "$products" > "$OUT/manifest.xml" <<'EOF'
import re, sys
m = open("manifest-key.xml").read()
m = re.sub(r"<iq:products>.*?</iq:products>", "<iq:products>\n" + sys.argv[1] + "        </iq:products>", m, flags=re.S)
m = re.sub(r'minApiLevel="[^"]*"', 'minApiLevel="3.1.0"', m)
print(m)
EOF
cat > "$OUT/build.jungle" <<'EOF'
project.manifest = manifest.xml
base.sourcePath = ../../source;../../source-key;../../source-real
base.resourcePath = ../../resources/strings;../../resources/drawables;../../resources-key/strings;../../resources-key/settings;../../resources-key/properties
base.excludeAnnotations = autopilot
EOF
cat > "$OUT/test.jungle" <<'EOF'
project.manifest = manifest.xml
base.sourcePath = ../../source;../../source-key;../../source-sim;../../test-key
base.resourcePath = ../../resources/strings;../../resources/drawables;../../resources-key/strings;../../resources-key/settings;../../resources-key-sim/properties
base.excludeAnnotations = autopilot
EOF
# The real app (not unit tests) with the autopilot: the whole Bluetooth key
# against the pretend car, under the watch's real app memory limit.
cat > "$OUT/auto.jungle" <<'EOF'
project.manifest = manifest.xml
base.sourcePath = ../../source;../../source-key;../../source-sim
base.resourcePath = ../../resources/strings;../../resources/drawables;../../resources-key/strings;../../resources-key/settings;../../resources-key-sim/properties
base.excludeAnnotations = noautopilot
EOF

echo -e "device\tbuild\ttests\tnote" > "$OUT/results.tsv"
for d in "${devices[@]}"; do
  log="$OUT/$d.build.log"
  if "$SDK/bin/monkeyc" -f "$OUT/build.jungle" -d "$d" -o "$OUT/$d.prg" -y ../../.developer_key -l 3 > "$log" 2>&1; then
    build=ok
  else
    build=FAIL
    echo -e "$d\tFAIL\t-\t$(grep -m1 ERROR "$log" | sed 's/.*ERROR: //' | cut -c1-140)" >> "$OUT/results.tsv"
    echo "$d: build FAIL"
    continue
  fi
  if [[ -n "${BUILD_ONLY:-}" ]]; then
    echo -e "$d\tok\t-\t" >> "$OUT/results.tsv"; echo "$d: build ok"; continue
  fi
  tlog="$OUT/$d.test.log"
  rm -f "$OUT/$d-test.prg" "$OUT/$d-auto.prg" # never run a stale build
  if ! "$SDK/bin/monkeyc" -f "$OUT/test.jungle" -d "$d" -o "$OUT/$d-test.prg" -y ../../.developer_key -l 3 --unit-test > "$tlog" 2>&1; then
    echo -e "$d\tok\tFAIL\ttest build failed" >> "$OUT/results.tsv"; echo "$d: test build FAIL"; continue
  fi
  out="$(timeout 120 "$SDK/bin/monkeydo" "$OUT/$d-test.prg" "$d" -t 2>&1)"
  if ! echo "$out" | grep -q "RESULTS\|Error"; then
    # No answer at all: the simulator is stuck, not the app. Restart it, try once more.
    echo "$d: simulator not answering, restarting it"
    pkill -f "monkeybrains.monkeydodeux"; pkill -f "ConnectIQ.app/Contents/MacOS/simulator"; sleep 2
    open "$SDK/bin/ConnectIQ.app"; sleep 10
    out="$(timeout 120 "$SDK/bin/monkeydo" "$OUT/$d-test.prg" "$d" -t 2>&1)"
  fi
  echo "$out" >> "$tlog"
  if echo "$out" | grep -q "^PASSED ("; then tests=PASS; else tests=FAIL; fi
  note=""
  [[ $tests == FAIL ]] && note="$(echo "$out" | grep -m1 -iE 'error|fail|out of memory' | cut -c1-140)"
  # The real app on this watch with the autopilot (real memory limit). It
  # prints one AUTOPILOT line; stop there, or after 90 s.
  if [[ $tests == PASS ]]; then
    if ! "$SDK/bin/monkeyc" -f "$OUT/auto.jungle" -d "$d" -o "$OUT/$d-auto.prg" -y ../../.developer_key -l 3 > "$OUT/$d.auto.log" 2>&1; then
      echo -e "$d\tok\tFAIL\tautopilot build failed" >> "$OUT/results.tsv"; echo "$d: autopilot build FAIL"; continue
    fi
    alog="$OUT/$d.autorun.log"
    "$SDK/bin/monkeydo" "$OUT/$d-auto.prg" "$d" > "$alog" 2>&1 &
    apid=$!
    for _ in $(seq 1 90); do
      grep -qE "AUTOPILOT|Error:|crash" "$alog" 2>/dev/null && break
      sleep 1
    done
    kill "$apid" 2>/dev/null
    pkill -f "$d-auto.prg" 2>/dev/null # (and the simulator runner it started)
    auto="$(grep -m1 "AUTOPILOT" "$alog")"
    if [[ $auto == "AUTOPILOT ok"* ]]; then
      note="${auto#AUTOPILOT }"
    else
      tests=FAIL
      note="app: $(grep -m1 -E "AUTOPILOT|Error:|crash" "$alog" | cut -c1-120)"
      [[ $note == "app: " ]] && note="app: no report in 90 s"
    fi
  fi
  echo -e "$d\t$build\t$tests\t$note" >> "$OUT/results.tsv"
  echo "$d: build $build, tests $tests $note"
done
# A dated copy, so a later single-watch run doesn't lose this one.
cp "$OUT/results.tsv" "$OUT/results-$(date +%Y%m%d-%H%M).tsv"
column -t -s $'\t' "$OUT/results.tsv"
