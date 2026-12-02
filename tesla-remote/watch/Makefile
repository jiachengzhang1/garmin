# Watch app build/test. Needs the Connect IQ SDK (install with Garmin's SDK Manager)
# and the shared developer key at ../../.developer_key (run `make devkey` in ~/Projects/garmin).
SDK ?= $(shell sed "s:/*$$::" "$(HOME)/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg" 2>/dev/null)
# Garmin's compiler needs Java. Use Homebrew's openjdk@21 if it's installed
# (it isn't on the system PATH by default).
JAVA_HOME_BREW := /opt/homebrew/opt/openjdk@21
ifneq ($(wildcard $(JAVA_HOME_BREW)/bin/java),)
export PATH := $(JAVA_HOME_BREW)/bin:$(PATH)
endif
SHELL := /bin/bash
MONKEYC := $(SDK)/bin/monkeyc
MONKEYDO := $(SDK)/bin/monkeydo
KEY := ../../.developer_key
DEVICE := fr970
OUT := bin/TeslaRemote.prg

.PHONY: build test sim sim-start release key key-release sim-key test-devices

# -l 3 = strict type checking: many bugs are caught at build time.
build:
	@mkdir -p bin
	"$(MONKEYC)" -f monkey.jungle -d $(DEVICE) -o $(OUT) -y $(KEY) -l 3 -w

# Opens Garmin's simulator if it isn't running yet.
sim-start:
	@pgrep -qf "ConnectIQ.app/Contents/MacOS" || { open "$(SDK)/bin/ConnectIQ.app"; sleep 6; }

# Unit tests run inside the simulator, with the simulator build (so the
# pretend car can be tested too). The runner's exit code is unreliable, so
# pass/fail is read from its summary line.
test: sim-start
	@mkdir -p bin
	"$(MONKEYC)" -f sim.jungle -d $(DEVICE) -o bin/test.prg -y $(KEY) -l 3 --unit-test
	@out="$$("$(MONKEYDO)" bin/test.prg $(DEVICE) -t 2>&1)"; echo "$$out" | sed -n '/^RESULTS/,$$p'; \
	echo "$$out" | grep -q "^PASSED (" || { echo "Watch unit tests FAILED"; exit 1; }
	@# ... and the key edition's own rules (key edition build, pretend car)
	"$(MONKEYC)" -f sim-key.jungle -d $(DEVICE) -o bin/test-key.prg -y $(KEY) -l 3 --unit-test
	@out="$$("$(MONKEYDO)" bin/test-key.prg $(DEVICE) -t 2>&1)"; echo "$$out" | sed -n '/^RESULTS/,$$p'; \
	echo "$$out" | grep -q "^PASSED (" || { echo "Key edition unit tests FAILED"; exit 1; }

# Try the app in the simulator against the PRETEND car:
#   terminal 1:  make -C ../server local      (pairing code 123456)
#   terminal 2:  make sim
sim: sim-start
	@mkdir -p bin
	"$(MONKEYC)" -f sim.jungle -d $(DEVICE) -o bin/TeslaRemote-sim.prg -y $(KEY) -l 3 -w
	"$(MONKEYDO)" bin/TeslaRemote-sim.prg $(DEVICE)

# Package for sideloading / private beta on the Connect IQ store.
release:
	@mkdir -p bin
	"$(MONKEYC)" -f monkey.jungle -e -o bin/TeslaRemote.iq -y $(KEY) -l 3 -r

# --- Key edition (Watch Key for Tesla, for friends): Bluetooth key only, ---
# --- no server, no internet permission. Separate app id (manifest-key.xml). ---
key:
	@mkdir -p bin
	"$(MONKEYC)" -f key.jungle -d $(DEVICE) -o bin/WatchKey.prg -y $(KEY) -l 3 -w

key-release:
	@mkdir -p bin
	"$(MONKEYC)" -f key.jungle -e -o bin/WatchKey.iq -y $(KEY) -l 3 -r

# Key edition in the simulator with the pretend car (a test VIN is preset).
sim-key: sim-start
	@mkdir -p bin
	"$(MONKEYC)" -f sim-key.jungle -d $(DEVICE) -o bin/WatchKey-sim.prg -y $(KEY) -l 3 -w
	"$(MONKEYDO)" bin/WatchKey-sim.prg $(DEVICE)

# Key edition on every watch in the SDK (Connect IQ 3.1+): build, unit tests,
# and the real app with an autopilot (setup, check, lock, unlock against the
# pretend car) under each watch's memory limit. Takes a while. Results:
# bin/devtest/results.tsv. One watch: tools/test-devices.sh fenix6
test-devices: sim-start
	tools/test-devices.sh
