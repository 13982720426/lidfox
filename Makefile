.PHONY: all test
all: build/thermal-check build/display-monitor

build/thermal-check: src/ThermalCheck.swift
	@mkdir -p build
	swiftc -O $< -o $@

build/display-monitor: tools/Display.swift
	@mkdir -p build
	swiftc -O $< -o $@

test: all
	@for f in src/lidfox src/lidfox-watchdog scripts/*.sh tests/*.sh; do /bin/bash -n "$$f" || exit 1; done
	plutil -lint config/org.lidfox.daemon.plist
	plutil -lint config/org.lidfox.watchdog.plist
	./src/lidfox validate config/config.conf
	/bin/bash tests/policy.sh
	/bin/bash tests/report.sh
	/bin/bash tests/watchdog.sh
	/bin/bash tests/health.sh
