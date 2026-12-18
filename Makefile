SHELL := /bin/sh

PROJECT_VERSION := 9

export PROJECT_VERSION

.PHONY: all build tools test lint validate clean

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

clean:
	rm -rf build
