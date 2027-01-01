import Foundation

enum PowerSource: String, Codable {
    case ac = "AC"
    case battery = "Battery"
    case unknown = "Unknown"
}

enum DisplayMode: String, Codable {
    case alwaysOn = "always-on"
    case system = "system"
    case lidOff = "lid-off"
}

struct LidFoxConfig: Codable {
    var displayMode: DisplayMode = .alwaysOn
    var enableDeepSave: Int = 1
    var deepSaveThreshold: Int = 20
    var lowBatteryThreshold: Int = 20
    var enableActiveSleep: Int = 1
    var sleepGraceSeconds: Int = 10
    var wakeRecheckCooldown: Int = 30
    var checkInterval: Int = 5
    var thermalThreshold: Int = 2
    var thermalResumeThreshold: Int = 1
    var logMaxBytes: Int = 1_048_576
    var logKeepFiles: Int = 5
    var batteryHysteresis: Int = 0

    var effectiveDeepThreshold: Int {
        max(deepSaveThreshold, lowBatteryThreshold)
    }

    static func parse(_ content: String) -> LidFoxConfig? {
        var cfg = LidFoxConfig()
        var seenKeys = Set<String>()

        for rawLine in content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let noComment = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let trimmed = noComment.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            let parts = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let valStr = parts[1].trimmingCharacters(in: .whitespaces)

            guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isUppercase || $0 == "_") }) else { return nil }
            guard !seenKeys.contains(key) else { return nil }
            seenKeys.insert(key)

            if key == "DISPLAY_MODE" {
                guard let mode = DisplayMode(rawValue: valStr) else { return nil }
                cfg.displayMode = mode
                continue
            }

            if key == "SCHEDULE_MODE" {
                guard ["off", "quiet-hours", "work-hours"].contains(valStr) else { return nil }
                continue
            }

            if key == "SCHEDULE_START" || key == "SCHEDULE_END" {
                let comps = valStr.split(separator: ":")
                guard comps.count == 2, comps[0].count == 2, comps[1].count == 2,
                      let hh = Int(comps[0]), let mm = Int(comps[1]),
                      (0...23).contains(hh), (0...59).contains(mm) else { return nil }
                continue
            }

            if key == "TRIGGER_PROCESSES" {
                let items = valStr.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard items.count <= 20 else { return nil }
                let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: ";|&$`<>()[]{}!\\'\"#="))
                for item in items {
                    guard item.count <= 64, item.unicodeScalars.allSatisfy({ !forbidden.contains($0) }) else { return nil }
                }
                continue
            }

            guard valStr.count >= 1, valStr.count <= 10, valStr.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let val = Int(valStr) else { return nil }

            switch key {
            case "LOW_BATTERY_THRESHOLD":
                guard (0...100).contains(val) else { return nil }
                cfg.lowBatteryThreshold = val
            case "DEEP_SAVE_THRESHOLD":
                guard (0...100).contains(val) else { return nil }
                cfg.deepSaveThreshold = val
            case "ENABLE_ACTIVE_SLEEP":
                guard (0...1).contains(val) else { return nil }
                cfg.enableActiveSleep = val
            case "ENABLE_DEEP_SAVE":
                guard (0...1).contains(val) else { return nil }
                cfg.enableDeepSave = val
            case "WAKE_ON_AC_PLUG":
                guard (0...1).contains(val) else { return nil }
            case "SLEEP_GRACE_SECONDS":
                guard (0...600).contains(val) else { return nil }
                cfg.sleepGraceSeconds = val
            case "WAKE_RECHECK_COOLDOWN":
                guard (5...600).contains(val) else { return nil }
                cfg.wakeRecheckCooldown = val
            case "CHECK_INTERVAL":
                guard (1...60).contains(val) else { return nil }
                cfg.checkInterval = val
            case "THERMAL_THRESHOLD":
                guard (0...3).contains(val) else { return nil }
                cfg.thermalThreshold = val
            case "THERMAL_RESUME_THRESHOLD":
                guard (0...3).contains(val) else { return nil }
                cfg.thermalResumeThreshold = val
            case "LOG_MAX_BYTES":
                guard (10240...2_147_483_647).contains(val) else { return nil }
                cfg.logMaxBytes = val
            case "LOG_KEEP_FILES":
                guard (1...20).contains(val) else { return nil }
                cfg.logKeepFiles = val
            case "BATTERY_HYSTERESIS":
                guard (0...10).contains(val) else { return nil }
                cfg.batteryHysteresis = val
            default:
                return nil
            }
        }

        guard cfg.thermalThreshold == 0 || cfg.thermalResumeThreshold < cfg.thermalThreshold else {
            return nil
        }
        return cfg
    }
}

struct HysteresisState: Codable {
    var deepSaveLatched: Bool = false
    var lowBatteryLatched: Bool = false

    mutating func update(src: PowerSource, pct: Int, lidClosed: String, config: LidFoxConfig) -> (deepSave: Bool, lowBattery: Bool) {
        if src == .ac || lidClosed == "No" {
            deepSaveLatched = false
            if src == .ac { lowBatteryLatched = false }
        }
        guard src == .battery, pct >= 0, pct <= 100 else {
            return (deepSaveLatched, lowBatteryLatched)
        }

        let h = config.batteryHysteresis
        let lowExit = min(100, config.lowBatteryThreshold + h)
        let deepExit = min(100, config.effectiveDeepThreshold + h)
        if pct <= config.lowBatteryThreshold {
            lowBatteryLatched = true
        } else if lowBatteryLatched && pct >= lowExit {
            lowBatteryLatched = false
        }

        if lidClosed == "Yes" {
            if pct <= config.effectiveDeepThreshold {
                deepSaveLatched = true
            } else if deepSaveLatched && pct >= deepExit {
                deepSaveLatched = false
            }
        }
        return (deepSaveLatched, lowBatteryLatched)
    }
}

struct PolicyDecision: Codable {
    let want: Int
    let reason: String
    let keepDisplayAwake: Bool
    let deepSaveEligible: Bool
    let activeSleepEligible: Bool
}

enum PolicyEngine {
    static func parsePower(_ text: String) -> (PowerSource, Int) {
        let src: PowerSource
        if text.contains("from 'AC Power'") {
            src = .ac
        } else if text.contains("from 'Battery Power'") {
            src = .battery
        } else {
            src = .unknown
        }

        var pct = -1
        if let range = text.range(of: #"InternalBattery[^%]*\s([0-9]{1,3})%"#, options: .regularExpression) {
            let sub = String(text[range])
            if let numRange = sub.range(of: #"[0-9]{1,3}(?=%)"#, options: .regularExpression),
               let parsed = Int(sub[numRange]) {
                pct = parsed
            }
        }
        return (src, pct)
    }

    static func evaluate(
        src: PowerSource,
        pct: Int,
        lidClosed: String,
        thermalThrottled: Bool,
        paused: Bool,
        config: LidFoxConfig
    ) -> PolicyDecision {
        let want: Int
        let reason: String

        if paused {
            want = 0; reason = "paused"
        } else if src == .battery && (pct < 0 || pct > 100) {
            want = 0; reason = "unknown_battery"
        } else if src == .battery && pct <= config.lowBatteryThreshold {
            want = 0; reason = "low_battery"
        } else if thermalThrottled {
            want = 0; reason = "thermal_protection"
        } else if src == .ac {
            want = 1; reason = "ac_power"
        } else if src == .battery {
            want = 1; reason = "battery_ok"
        } else {
            want = 0; reason = "unknown_power"
        }

        let keepDisplay: Bool
        if want == 0 {
            keepDisplay = false
        } else {
            switch config.displayMode {
            case .alwaysOn: keepDisplay = true
            case .system: keepDisplay = false
            case .lidOff: keepDisplay = (lidClosed != "Yes")
            }
        }

        let deepEligible = !paused && config.enableDeepSave == 1 && src == .battery &&
            lidClosed == "Yes" && pct >= 0 && pct <= config.effectiveDeepThreshold
        let sleepEligible = !paused && config.enableActiveSleep == 1 && src == .battery &&
            lidClosed == "Yes" && pct >= 0 && pct <= config.lowBatteryThreshold

        return PolicyDecision(
            want: want,
            reason: reason,
            keepDisplayAwake: keepDisplay,
            deepSaveEligible: deepEligible,
            activeSleepEligible: sleepEligible
        )
    }
}

func loadConfigFile(_ path: String) -> LidFoxConfig? {
    guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    return LidFoxConfig.parse(content)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    fputs("Usage: lidfox-core {validate|parse-power|eval}\n", stderr)
    exit(2)
}

switch cmd {
case "validate":
    let path = args.dropFirst().first ?? "/Library/PrivilegedHelperTools/org.lidfox.daemon/config.conf"
    guard loadConfigFile(path) != nil else {
        fputs("Invalid config: \(path)\n", stderr)
        exit(1)
    }
    exit(0)

case "parse-power":
    let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let (src, pct) = PolicyEngine.parsePower(input)
    print("\(src.rawValue) \(pct)")

case "eval":
    var srcStr = "Unknown"
    var pct = -1
    var lid = "Unknown"
    var therm = false
    var paused = false
    var json = false
    var cfg = LidFoxConfig()

    var i = 1
    while i < args.count {
        switch args[i] {
        case "--power":
            i += 1; if i < args.count { srcStr = args[i] }
        case "--pct":
            i += 1; if i < args.count { pct = Int(args[i]) ?? -1 }
        case "--lid":
            i += 1; if i < args.count { lid = args[i] }
        case "--thermal":
            i += 1; if i < args.count { therm = (args[i] == "1") }
        case "--paused":
            i += 1; if i < args.count { paused = (args[i] == "1") }
        case "--config":
            i += 1
            if i < args.count {
                guard let loaded = loadConfigFile(args[i]) else { exit(1) }
                cfg = loaded
            }
        case "--json":
            json = true
        default:
            exit(2)
        }
        i += 1
    }

    let src = PowerSource(rawValue: srcStr) ?? .unknown
    let decision = PolicyEngine.evaluate(
        src: src,
        pct: pct,
        lidClosed: lid,
        thermalThrottled: therm,
        paused: paused,
        config: cfg
    )
    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(decision), let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    } else {
        print("\(decision.want) \(decision.reason) \(decision.keepDisplayAwake ? 1 : 0) \(decision.deepSaveEligible ? 1 : 0) \(decision.activeSleepEligible ? 1 : 0)")
    }

    case "eval-hysteresis":
        // stdin lines: "<src> <pct> <lid> <deepThresh> <lowThresh> <hysteresis>"
        var cfg = LidFoxConfig()
        var state = HysteresisState()
        let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in input.split(whereSeparator: \.isNewline) {
            let cols = line.split(separator: " ").map(String.init)
            guard cols.count >= 6,
                  let pct = Int(cols[1]),
                  let dT = Int(cols[3]),
                  let lT = Int(cols[4]),
                  let h = Int(cols[5]) else { exit(2) }
            cfg.deepSaveThreshold = dT
            cfg.lowBatteryThreshold = lT
            cfg.batteryHysteresis = h
            let src = PowerSource(rawValue: cols[0]) ?? .unknown
            let res = state.update(src: src, pct: pct, lidClosed: cols[2], config: cfg)
            print("\(res.deepSave ? 1 : 0) \(res.lowBattery ? 1 : 0)")
        }

    default:
        fputs("Unknown command: \(cmd)\n", stderr)
        exit(2)
    }
