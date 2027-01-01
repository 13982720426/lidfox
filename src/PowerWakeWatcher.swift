import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

struct WakeBoostPolicy {
    static func shouldBoost(
        isAC: Bool,
        flagExists: Bool,
        lastBoostAt: TimeInterval?,
        now: TimeInterval,
        cooldown: TimeInterval = 10
    ) -> Bool {
        guard isAC, flagExists else { return false }
        if let last = lastBoostAt, (now - last) < cooldown {
            return false
        }
        return true
    }
}

final class PowerWakeWatcher {
    private let flagPath: String
    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var lastBoostAt: TimeInterval?

    init(flagPath: String) {
        self.flagPath = flagPath
    }

    func run() -> Never {
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        rootPort = IORegisterForSystemPower(
            selfPtr,
            &notifyPort,
            { refcon, _, messageType, messageArgument in
                guard let refcon else { return }
                let watcher = Unmanaged<PowerWakeWatcher>.fromOpaque(refcon).takeUnretainedValue()
                watcher.handlePowerMessage(type: messageType, arg: messageArgument)
            },
            &notifier
        )
        if let port = notifyPort {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        }

        if let src = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let watcher = Unmanaged<PowerWakeWatcher>.fromOpaque(context).takeUnretainedValue()
            watcher.evaluateBoost(reason: "power_source")
        }, selfPtr)?.takeRetainedValue() {
            powerSourceRunLoopSource = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }

        RunLoop.main.run()
        exit(0)
    }

    private func handlePowerMessage(type: UInt32, arg: UnsafeMutableRawPointer?) {
        // IOKit message constants (0xe0000270 = CanSystemSleep, 0xe0000280 = SystemWillSleep, 0xe0000300 = SystemHasPoweredOn)
        let kCanSystemSleep: UInt32 = 0xe0000270
        let kSystemWillSleep: UInt32 = 0xe0000280
        let kSystemHasPoweredOn: UInt32 = 0xe0000300

        if type == kCanSystemSleep || type == kSystemWillSleep {
            if rootPort != 0 {
                IOAllowPowerChange(rootPort, Int(bitPattern: arg))
            }
            return
        }
        if type == kSystemHasPoweredOn {
            evaluateBoost(reason: "system_wake")
        }
    }

    private func isACPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else {
            return false
        }
        return type == kIOPSACPowerValue
    }

    private func evaluateBoost(reason: String) {
        let now = Date().timeIntervalSince1970
        let flagExists = FileManager.default.fileExists(atPath: flagPath)
        guard WakeBoostPolicy.shouldBoost(
            isAC: isACPower(),
            flagExists: flagExists,
            lastBoostAt: lastBoostAt,
            now: now
        ) else {
            return
        }
        lastBoostAt = now
        let pm = Process()
        pm.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        pm.arguments = ["-a", "disablesleep", "1"]
        pm.standardOutput = FileHandle.nullDevice
        pm.standardError = FileHandle.nullDevice
        try? pm.run()
        pm.waitUntilExit()

        let caf = Process()
        caf.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        caf.arguments = ["-u", "-t", "5"]
        caf.standardOutput = FileHandle.nullDevice
        caf.standardError = FileHandle.nullDevice
        try? caf.run()

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        print("\(df.string(from: Date())) [POWER] ac wake boost applied reason=\(reason)")
        fflush(stdout)
    }
}

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func runSelfTest() -> Int32 {
    check(!WakeBoostPolicy.shouldBoost(isAC: false, flagExists: true, lastBoostAt: nil, now: 100), "battery must not boost")
    check(!WakeBoostPolicy.shouldBoost(isAC: true, flagExists: false, lastBoostAt: nil, now: 100), "missing flag must not boost")
    check(WakeBoostPolicy.shouldBoost(isAC: true, flagExists: true, lastBoostAt: nil, now: 100), "AC + flag must boost")
    check(!WakeBoostPolicy.shouldBoost(isAC: true, flagExists: true, lastBoostAt: 95, now: 100), "within cooldown must not boost")
    check(WakeBoostPolicy.shouldBoost(isAC: true, flagExists: true, lastBoostAt: 89, now: 100), "after cooldown must boost")
    print("PASS power wake watcher 5 scenarios")
    return 0
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--self-test" {
    exit(runSelfTest())
} else if args.first == "--watch", args.count >= 2 {
    PowerWakeWatcher(flagPath: args[1]).run()
} else {
    fputs("Usage: lidfox-wake {--watch <flag-file> | --self-test}\n", stderr)
    exit(2)
}
