SHELL := /bin/sh

PROJECT_VERSION_MAJOR := 9
PROJECT_VERSION_MINOR := 0
PROJECT_VERSION := $(PROJECT_VERSION_MAJOR).$(PROJECT_VERSION_MINOR)

export PROJECT_VERSION

.PHONY: all build tools test lint validate fingerprints clean

all: build

build:
	./scripts/build.sh

tools:
	./scripts/toolchain.sh

test:
	./tests/run.sh

lint:
	./scripts/lint-manifest.sh

validate: tools
	./scripts/validate.sh

fingerprints:
	./scripts/fingerprints.sh

clean:
	rm -rf build
