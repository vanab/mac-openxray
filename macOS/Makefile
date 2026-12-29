.PHONY: all dependencies engine unpackers package installer verify test preview metal-test smoke flights

all: package

dependencies:
	./scripts/dependencies.sh

engine: dependencies
	./scripts/engine.sh

unpackers:
	./scripts/gog-dependencies.sh

package: engine unpackers
	./scripts/package.sh

installer: package
	./scripts/installer.sh

flights: engine
	./scripts/flights.sh

verify:
	./scripts/verify.sh

test:
	./scripts/test.sh

preview:
	./scripts/preview.sh

metal-test: engine
	./scripts/metal-test.sh

smoke: verify
	./scripts/smoke-test.sh
