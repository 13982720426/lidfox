ARCH := $(shell uname -m)
SWIFT_TARGET := $(ARCH)-apple-macos13.0
SWIFTC := swiftc -O -target $(SWIFT_TARGET)

.PHONY: all test
all: build/thermal-check build/display-monitor build/lidfox-core build/lidfox-ctl build/lidfox-sched build/lidfox-power build/lidfox-mcp build/lidfox-wake build/LidFox.app/Contents/MacOS/LidFox

build/thermal-check: src/ThermalCheck.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@

build/lidfox-core: src/LidFoxCore.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@

build/lidfox-ctl: src/LidFoxControl.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@

build/lidfox-sched: src/LidFoxScheduler.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@

build/lidfox-power: src/LidFoxPower.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@

build/lidfox-mcp: src/LidFoxMCP.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@

build/lidfox-wake: src/PowerWakeWatcher.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@ -framework IOKit

build/LidFox.app/Contents/MacOS/LidFox: src/LidFoxApp.swift src/LidLockStateMachine.swift config/LidFoxApp-Info.plist config/AppIcon.icns
	@mkdir -p build/LidFox.app/Contents/MacOS build/LidFox.app/Contents/Resources
	@cp config/LidFoxApp-Info.plist build/LidFox.app/Contents/Info.plist
	@cp config/AppIcon.icns build/LidFox.app/Contents/Resources/AppIcon.icns
	$(SWIFTC) -parse-as-library src/LidLockStateMachine.swift src/LidFoxApp.swift -o $@
	codesign --force --sign - build/LidFox.app

build/display-monitor: tools/Display.swift
	@mkdir -p build
	$(SWIFTC) $< -o $@

test: all
	@for f in src/lidfox src/lidfox-watchdog scripts/*.sh tests/*.sh; do /bin/bash -n "$$f" || exit 1; done
	plutil -lint config/org.lidfox.daemon.plist
	plutil -lint config/org.lidfox.watchdog.plist
	plutil -lint config/LidFoxApp-Info.plist
	./src/lidfox validate config/config.conf
	/bin/bash tests/policy.sh
	/bin/bash tests/report.sh
	/bin/bash tests/watchdog.sh
	/bin/bash tests/health.sh
	/bin/bash tests/cli.sh
	/bin/bash tests/core_parity.sh
	/bin/bash tests/control_plane.sh
	/bin/bash tests/scheduler.sh
	/bin/bash tests/power_v16.sh
	./build/lidfox-wake --self-test
	/bin/bash tests/mcp_and_ui.sh
