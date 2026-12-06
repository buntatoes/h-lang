.PHONY: all bootstrap self test snapshot windows install clean

BUILD_DIR ?= build

all: bootstrap

bootstrap:
	OUT_DIR="$(BUILD_DIR)" ./scripts/bootstrap.sh

self:
	HLC="$(BUILD_DIR)/bin/hlc" OUT_DIR="$(BUILD_DIR)" ./scripts/build-self.sh

test:
	BUILD_DIR="$(BUILD_DIR)" ./scripts/test-all.sh

snapshot:
	"$(BUILD_DIR)/bin/hlc" --emit-c compiler/ -o bootstrap/hlc_seed.c
	"$(BUILD_DIR)/bin/hlc" --cfg no_llvm --emit-c compiler/ -o bootstrap/hlc_seed_nollvm.c

windows:
	HLC="$(BUILD_DIR)/bin/hlc" ./scripts/build-win.sh

install:
	./scripts/install.sh

clean:
	rm -rf "$(BUILD_DIR)" build-self build-win
