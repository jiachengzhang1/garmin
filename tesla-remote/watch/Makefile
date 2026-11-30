# Watch app build/test. Needs the Connect IQ SDK (install with Garmin's SDK Manager)
# and the shared developer key at ../../.developer_key (run `make devkey` in ~/Projects/garmin).
SDK ?= $(shell cat "$(HOME)/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg" 2>/dev/null)
MONKEYC := $(SDK)/bin/monkeyc
MONKEYDO := $(SDK)/bin/monkeydo
KEY := ../../.developer_key
DEVICE := fr970
OUT := bin/TeslaRemote.prg

.PHONY: build test sim release

# -l 3 = strict type checking: many bugs are caught at build time.
build:
	@mkdir -p bin
	"$(MONKEYC)" -f monkey.jungle -d $(DEVICE) -o $(OUT) -y $(KEY) -l 3 -w

# Unit tests run inside the simulator (open the Simulator app first).
test:
	@mkdir -p bin
	"$(MONKEYC)" -f monkey.jungle -d $(DEVICE) -o bin/test.prg -y $(KEY) -l 3 --unit-test
	"$(MONKEYDO)" bin/test.prg $(DEVICE) -t

# Try it in the simulator. In the simulator's app settings, set Server URL to
# http://127.0.0.1:8080 while `make local` runs in ../server.
sim: build
	"$(MONKEYDO)" $(OUT) $(DEVICE)

# Package for sideloading / private beta on the Connect IQ store.
release:
	@mkdir -p bin
	"$(MONKEYC)" -f monkey.jungle -e -o bin/TeslaRemote.iq -y $(KEY) -l 3 -r
