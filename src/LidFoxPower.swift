import Foundation

struct ProfilePreset: Codable, Equatable {
    let name: String
    let displayMode: String
    let deepSaveThreshold: Int
    let lowBatteryThreshold: Int
}

struct ProfileDiffItem: Codable, Equatable {
    let key: String
    let from: String
    let to: String
}

enum ProfileManager {
    static let presets: [String: ProfilePreset] = [
        "daily": ProfilePreset(name: "daily", displayMode: "always-on", deepSaveThreshold: 20, lowBatteryThreshold: 20),
        "remote": ProfilePreset(name: "remote", displayMode: "always-on", deepSaveThreshold: 35, lowBatteryThreshold: 20),
        "saver": ProfilePreset(name: "saver", displayMode: "system", deepSaveThreshold: 50, lowBatteryThreshold: 25),
        "endurance": ProfilePreset(name: "endurance", displayMode: "lid-off", deepSaveThreshold: 100, lowBatteryThreshold: 100),
        "server": ProfilePreset(name: "server", displayMode: "always-on", deepSaveThreshold: 15, lowBatteryThreshold: 10)
    ]

    static func previewDiff(to presetName: String, current: [String: String]) -> [ProfileDiffItem]? {
        guard let preset = presets[presetName] else { return nil }
        let target: [String: String] = [
            "displayMode": preset.displayMode,
            "deepSaveThreshold": "\(preset.deepSaveThreshold)",
            "lowBatteryThreshold": "\(preset.lowBatteryThreshold)"
        ]
        var diffs: [ProfileDiffItem] = []
        for k in target.keys.sorted() {
            let cur = current[k] ?? ""
            let nxt = target[k] ?? ""
            if cur != nxt {
                diffs.append(ProfileDiffItem(key: k, from: cur, to: nxt))
            }
        }
        return diffs
    }
}

struct WakeEventRecord: Codable, Equatable {
    let id: String
    let owner: String
    let wakeEpoch: Int64
    var scheduled: Bool
    var darkWakeObserved: Bool
    var fullWakeObserved: Bool
    var networkReachable: Bool?
    var remoteVerified: Bool?
}

final class WakeManager {
    static let lidfoxOwner = "org.lidfox.daemon"
    private(set) var events: [WakeEventRecord] = []

    func schedule(id: String, wakeEpoch: Int64, wallNow: Int64) -> Bool {
        guard wakeEpoch > wallNow else { return false }
        events.removeAll { $0.id == id }
        events.append(WakeEventRecord(
            id: id,
            owner: Self.lidfoxOwner,
            wakeEpoch: wakeEpoch,
            scheduled: true,
            darkWakeObserved: false,
            fullWakeObserved: false,
            networkReachable: nil,
            remoteVerified: nil
        ))
        return true
    }

    func cancelOwned(id: String) -> Bool {
        let before = events.count
        events.removeAll { $0.id == id && $0.owner == Self.lidfoxOwner }
        return events.count < before
    }

    func cancelAllOwned() -> Int {
        let owned = events.filter { $0.owner == Self.lidfoxOwner }.count
        events.removeAll { $0.owner == Self.lidfoxOwner }
        return owned
    }
}

struct ShutdownConfig: Codable {
    var scheduledShutdownEnabled: Bool = false
    var lowBatteryShutdownEnabled: Bool = false
    var wakeThenShutdownEnabled: Bool = false
    var lowBatteryShutdownThreshold: Int = 5
    var sleepThreshold: Int = 20
}

enum ShutdownDecision: String {
    case disabled
    case skippedMissed = "skipped_missed"
    case cancelledAC = "cancelled_ac"
    case cancelledLidOpen = "cancelled_lid_open"
    case cancelledUser = "cancelled_user"
    case cancelledUnsavedDocs = "cancelled_unsaved_docs"
    case cancelledNotAwake = "cancelled_not_awake"
    case cancelledNotLoggedIn = "cancelled_not_logged_in"
    case rejectedThreshold = "rejected_threshold"
    case allowedShutdown = "allowed_shutdown"
}

enum ShutdownPolicy {
    static func evaluateScheduled(
        config: ShutdownConfig,
        authorized: Bool,
        systemAwake: Bool,
        userLoggedIn: Bool,
        missed: Bool,
        fromWakeEvent: Bool,
        userCancelled: Bool,
        unsavedDocs: Bool
    ) -> ShutdownDecision {
        guard config.scheduledShutdownEnabled, authorized else { return .disabled }
        if fromWakeEvent && !config.wakeThenShutdownEnabled { return .disabled }
        if missed { return .skippedMissed }
        if !systemAwake { return .cancelledNotAwake }
        if !userLoggedIn { return .cancelledNotLoggedIn }
        if userCancelled { return .cancelledUser }
        if unsavedDocs { return .cancelledUnsavedDocs }
        return .allowedShutdown
    }

    static func evaluateLowBattery(
        config: ShutdownConfig,
        powerSource: String,
        batteryPct: Int,
        lidClosed: String,
        systemAwake: Bool,
        userCancelled: Bool,
        unsavedDocs: Bool
    ) -> ShutdownDecision {
        guard config.lowBatteryShutdownEnabled else { return .disabled }
        guard config.lowBatteryShutdownThreshold < config.sleepThreshold else { return .rejectedThreshold }
        if powerSource == "AC" { return .cancelledAC }
        if lidClosed != "Yes" { return .cancelledLidOpen }
        if !systemAwake { return .cancelledNotAwake }
        if userCancelled { return .cancelledUser }
        if unsavedDocs { return .cancelledUnsavedDocs }
        if powerSource == "Battery", batteryPct >= 0, batteryPct <= config.lowBatteryShutdownThreshold {
            return .allowedShutdown
        }
        return .disabled
    }
}

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func runSelfTest() -> Int32 {
    // 1. Profile diff preview
    let cur = ["displayMode": "always-on", "deepSaveThreshold": "20", "lowBatteryThreshold": "20"]
    guard let diffs = ProfileManager.previewDiff(to: "remote", current: cur) else { return 1 }
    check(diffs.count == 1, "remote profile diff count")
    check(ProfileManager.previewDiff(to: "nonexistent", current: cur) == nil, "nonexistent profile nil")

    // 2. WakeManager ownership & validation
    let wm = WakeManager()
    check(!wm.schedule(id: "past", wakeEpoch: 900, wallNow: 1000), "reject past wake")
    check(wm.schedule(id: "morning", wakeEpoch: 2000, wallNow: 1000), "accept future wake")
    check(wm.events.count == 1 && wm.events[0].networkReachable == nil && wm.events[0].remoteVerified == nil, "wake event initial state")
    check(wm.cancelOwned(id: "morning"), "cancel owned wake")
    check(wm.events.isEmpty, "wake events cleared")

    // 3. Safe shutdown guards (default disabled, missed skipped, AC/lid/unsavedDocs/notLoggedIn cancel)
    var cfg = ShutdownConfig()
    check(ShutdownPolicy.evaluateScheduled(config: cfg, authorized: true, systemAwake: true, userLoggedIn: true, missed: false, fromWakeEvent: false, userCancelled: false, unsavedDocs: false) == .disabled, "default disabled")
    cfg.scheduledShutdownEnabled = true
    check(ShutdownPolicy.evaluateScheduled(config: cfg, authorized: true, systemAwake: true, userLoggedIn: true, missed: true, fromWakeEvent: false, userCancelled: false, unsavedDocs: false) == .skippedMissed, "missed skipped")
    check(ShutdownPolicy.evaluateScheduled(config: cfg, authorized: true, systemAwake: true, userLoggedIn: false, missed: false, fromWakeEvent: false, userCancelled: false, unsavedDocs: false) == .cancelledNotLoggedIn, "not logged in")
    check(ShutdownPolicy.evaluateScheduled(config: cfg, authorized: true, systemAwake: true, userLoggedIn: true, missed: false, fromWakeEvent: true, userCancelled: false, unsavedDocs: false) == .disabled, "wake then shutdown disabled")
    check(ShutdownPolicy.evaluateScheduled(config: cfg, authorized: true, systemAwake: true, userLoggedIn: true, missed: false, fromWakeEvent: false, userCancelled: false, unsavedDocs: true) == .cancelledUnsavedDocs, "unsaved docs")
    check(ShutdownPolicy.evaluateScheduled(config: cfg, authorized: true, systemAwake: true, userLoggedIn: true, missed: false, fromWakeEvent: false, userCancelled: false, unsavedDocs: false) == .allowedShutdown, "allowed scheduled")

    cfg.lowBatteryShutdownEnabled = true
    check(ShutdownPolicy.evaluateLowBattery(config: cfg, powerSource: "AC", batteryPct: 4, lidClosed: "Yes", systemAwake: true, userCancelled: false, unsavedDocs: false) == .cancelledAC, "AC cancels low batt shutdown")
    check(ShutdownPolicy.evaluateLowBattery(config: cfg, powerSource: "Battery", batteryPct: 4, lidClosed: "No", systemAwake: true, userCancelled: false, unsavedDocs: false) == .cancelledLidOpen, "lid open cancels low batt shutdown")
    check(ShutdownPolicy.evaluateLowBattery(config: cfg, powerSource: "Battery", batteryPct: 4, lidClosed: "Yes", systemAwake: true, userCancelled: false, unsavedDocs: false) == .allowedShutdown, "low batt shutdown allowed")

    print("PASS power v1.6 profiles, wake ownership, and safe shutdown")
    return 0
}

if CommandLine.arguments.dropFirst().first == "--self-test" {
    exit(runSelfTest())
} else {
    fputs("Usage: lidfox-power --self-test\n", stderr)
    exit(2)
}
