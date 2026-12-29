.PHONY: all dependencies engine unpackers package installer verify test preview metal-test smoke flights measure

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

flights: dependencies
	./scripts/engine.sh --flightbench
	./scripts/flights.sh

measure: .build/measure

.build/measure: $(wildcard Core/*.swift) Flights/CampaignSave.swift Flights/Measure.swift
	mkdir -p .build
	xcrun swiftc -swift-version 6 -target arm64-apple-macosx14.0 \
		-module-cache-path "$(CURDIR)/.build/ModuleCache" -o $@ $^

verify:
	./scripts/verify.sh

test: measure
	./scripts/test.sh
	/usr/bin/python3 -B Tests/MeasureTests.py

preview:
	./scripts/preview.sh

metal-test: engine
	./scripts/metal-test.sh

smoke: verify
	./scripts/smoke-test.sh
