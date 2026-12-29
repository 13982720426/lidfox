.PHONY: all test
all: build/thermal-check build/display-monitor

build/thermal-check: src/ThermalCheck.swift
	@mkdir -p build
	swiftc -O $< -o $@

build/display-monitor: tools/Display.swift
	@mkdir -p build
	swiftc -O $< -o $@

test: all
	@for f in src/lidfox scripts/*.sh tests/*.sh; do /bin/bash -n "$$f" || exit 1; done
	plutil -lint config/org.lidfox.daemon.plist
	./src/lidfox validate config/config.conf
	/bin/bash tests/policy.sh
	/bin/bash tests/report.sh
