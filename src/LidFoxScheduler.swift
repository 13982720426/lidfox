import Foundation
import Darwin

struct TempOverride: Codable, Equatable {
    let id: String
    let key: String
    let value: String
    let expiresAtMonotonic: Int64
}

struct SessionLease: Codable, Equatable {
    let id: String
    let ownerPID: Int32?
    let reason: String
    let expiresAtMonotonic: Int64
    let action: String
}

enum ScheduleKind: String, Codable {
    case once
    case daily
    case weekdays
    case weekends
    case interval
}

enum ScheduleAction: String, Codable {
    case keepAwake = "keep-awake"
    case allowSleep = "allow-sleep"
    case sleepNow = "sleep"
    case displayOff = "display-off"
    case lock
    case shutdown
}

struct ScheduleRule: Codable {
    let id: String
    let enabled: Bool
    let timeZoneID: String
    let kind: ScheduleKind
    let action: ScheduleAction
    let startHour: Int?
    let startMinute: Int?
    let endHour: Int?
    let endMinute: Int?
    let onceEpoch: Int64?
    let intervalSeconds: Int64?
    let lastScheduledEpoch: Int64?
}

struct SchedulerOutput: Codable {
    let activeSessions: [String]
    let activeTempOverrides: [String: String]
    let activeWindowActions: [String]
    let triggeredOneShots: [String]
    let skippedMissed: [String]
}

final class SchedulerEngine {
    private(set) var overrides: [TempOverride] = []
    private(set) var sessions: [SessionLease] = []
    private(set) var executedDedupKeys: Set<String> = []
    static let maxLeaseSeconds: Int64 = 86_400

    static func isPIDAlive(_ pid: Int32) -> Bool {
        if pid <= 0 { return false }
        return kill(pid, 0) == 0
    }

    func addOverride(id: String, key: String, value: String, durationSeconds: Int64, monotonicNow: Int64) -> Bool {
        guard durationSeconds > 0, durationSeconds <= Self.maxLeaseSeconds else { return false }
        overrides.removeAll { $0.id == id }
        overrides.append(TempOverride(id: id, key: key, value: value, expiresAtMonotonic: monotonicNow + durationSeconds))
        return true
    }

    func addSession(id: String, ownerPID: Int32?, reason: String, durationSeconds: Int64, monotonicNow: Int64, action: String = "keep-awake") -> Bool {
        guard durationSeconds > 0, durationSeconds <= Self.maxLeaseSeconds else { return false }
        sessions.removeAll { $0.id == id }
        sessions.append(SessionLease(id: id, ownerPID: ownerPID, reason: reason, expiresAtMonotonic: monotonicNow + durationSeconds, action: action))
        return true
    }

    func endSession(id: String) {
        sessions.removeAll { $0.id == id }
    }

    func prune(monotonicNow: Int64, pidChecker: (Int32) -> Bool = isPIDAlive) {
        overrides.removeAll { monotonicNow >= $0.expiresAtMonotonic }
        sessions.removeAll { lease in
            if monotonicNow >= lease.expiresAtMonotonic { return true }
            if let pid = lease.ownerPID, !pidChecker(pid) { return true }
            return false
        }
    }

    func evaluate(
        rules: [ScheduleRule],
        monotonicNow: Int64,
        wallNow: Int64,
        previousWallNow: Int64?,
        pidChecker: (Int32) -> Bool = isPIDAlive
    ) -> SchedulerOutput {
        prune(monotonicNow: monotonicNow, pidChecker: pidChecker)

        var overrideMap: [String: String] = [:]
        for o in overrides { overrideMap[o.key] = o.value }

        var windowActions: [String] = []
        var triggered: [String] = []
        var skipped: [String] = []

        let wallDate = Date(timeIntervalSince1970: TimeInterval(wallNow))
        let prevWall = previousWallNow ?? wallNow
        let wokeOrJumped = (wallNow - prevWall) > 120

        for rule in rules where rule.enabled {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: rule.timeZoneID) ?? TimeZone(secondsFromGMT: 0)!

            switch rule.kind {
            case .once:
                guard let target = rule.onceEpoch else { continue }
                let dedup = "\(rule.id):\(target)"
                if executedDedupKeys.contains(dedup) { continue }
                if wallNow >= target {
                    if wokeOrJumped && target < wallNow - 60 {
                        executedDedupKeys.insert(dedup)
                        skipped.append("\(rule.id):missed_skipped")
                    } else {
                        executedDedupKeys.insert(dedup)
                        triggered.append("\(rule.id):\(rule.action.rawValue)")
                    }
                }

            case .daily, .weekdays, .weekends:
                guard let sh = rule.startHour, let sm = rule.startMinute,
                      let eh = rule.endHour, let em = rule.endMinute else { continue }
                let comps = cal.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: wallDate)
                guard let curH = comps.hour, let curM = comps.minute, let weekday = comps.weekday else { continue }
                let curMin = curH * 60 + curM
                let startMin = sh * 60 + sm
                let endMin = eh * 60 + em

                let isCrossMidnight = endMin <= startMin
                var checkWeekday = weekday
                var inWindow = false

                if !isCrossMidnight {
                    inWindow = (curMin >= startMin && curMin < endMin)
                } else {
                    if curMin >= startMin {
                        inWindow = true
                    } else if curMin < endMin {
                        inWindow = true
                        // 跨午夜归属开始日
                        checkWeekday = (weekday == 1) ? 7 : (weekday - 1)
                    }
                }

                let dayMatches: Bool
                switch rule.kind {
                case .daily: dayMatches = true
                case .weekdays: dayMatches = (2...6).contains(checkWeekday)
                case .weekends: dayMatches = (checkWeekday == 1 || checkWeekday == 7)
                default: dayMatches = false
                }

                if dayMatches && inWindow {
                    windowActions.append("\(rule.id):\(rule.action.rawValue)")
                }

            case .interval:
                guard let step = rule.intervalSeconds, step > 0 else { continue }
                let base = rule.lastScheduledEpoch ?? wallNow
                if wallNow >= base + step {
                    let slot = base + ((wallNow - base) / step) * step
                    let dedup = "\(rule.id):\(slot)"
                    if !executedDedupKeys.contains(dedup) {
                        executedDedupKeys.insert(dedup)
                        triggered.append("\(rule.id):\(rule.action.rawValue)")
                    }
                }
            }
        }

        return SchedulerOutput(
            activeSessions: sessions.map(\.id),
            activeTempOverrides: overrideMap,
            activeWindowActions: windowActions,
            triggeredOneShots: triggered,
            skippedMissed: skipped
        )
    }
}

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func runSelfTest() -> Int32 {
    let eng = SchedulerEngine()
    // 1. Lease cap > 86400 rejected
    check(!eng.addSession(id: "too-long", ownerPID: nil, reason: "test", durationSeconds: 90_000, monotonicNow: 100), "lease cap > 86400")

    // 2. Union of multiple sessions + dead PID (kill -9 simulation)
    var alivePIDs: Set<Int32> = [1001, 1002]
    check(eng.addSession(id: "s1", ownerPID: 1001, reason: "build", durationSeconds: 3600, monotonicNow: 100), "add s1")
    check(eng.addSession(id: "s2", ownerPID: 1002, reason: "agent", durationSeconds: 7200, monotonicNow: 100), "add s2")
    check(eng.addOverride(id: "ov1", key: "LOW_BATTERY_THRESHOLD", value: "80", durationSeconds: 1800, monotonicNow: 100), "add ov1")

    var out = eng.evaluate(rules: [], monotonicNow: 200, wallNow: 1_700_000_000, previousWallNow: 1_700_000_000) { alivePIDs.contains($0) }
    check(out.activeSessions == ["s1", "s2"], "both sessions active")
    check(out.activeTempOverrides["LOW_BATTERY_THRESHOLD"] == "80", "temp override active")

    // Simulate kill -9 on s1 (PID 1001 dead), s2 remains active
    alivePIDs.remove(1001)
    out = eng.evaluate(rules: [], monotonicNow: 210, wallNow: 1_700_000_010, previousWallNow: 1_700_000_000) { alivePIDs.contains($0) }
    check(out.activeSessions == ["s2"], "dead PID pruned")

    // Override expires at monotonic 1900 without touching permanent config
    out = eng.evaluate(rules: [], monotonicNow: 1900, wallNow: 1_700_001_800, previousWallNow: 1_700_001_795) { alivePIDs.contains($0) }
    check(out.activeTempOverrides.isEmpty, "override expired")
    check(out.activeSessions == ["s2"], "s2 still active")

    // 3. Cross-midnight weekday rule (Friday 22:00 -> Saturday 02:00 UTC)
    let crossRule = ScheduleRule(
        id: "work-night",
        enabled: true,
        timeZoneID: "UTC",
        kind: .weekdays,
        action: .keepAwake,
        startHour: 22,
        startMinute: 0,
        endHour: 2,
        endMinute: 0,
        onceEpoch: nil,
        intervalSeconds: nil,
        lastScheduledEpoch: nil
    )
    let sat0100UTC: Int64 = 1_798_246_800
    out = eng.evaluate(rules: [crossRule], monotonicNow: 2000, wallNow: sat0100UTC, previousWallNow: sat0100UTC - 5) { alivePIDs.contains($0) }
    check(out.activeWindowActions == ["work-night:keep-awake"], "cross-midnight Friday->Saturday matched")

    let sun0100UTC: Int64 = 1_798_333_200
    out = eng.evaluate(rules: [crossRule], monotonicNow: 2005, wallNow: sun0100UTC, previousWallNow: sun0100UTC - 5) { alivePIDs.contains($0) }
    check(out.activeWindowActions.isEmpty, "cross-midnight Saturday->Sunday skipped")

    // 4. Missed one-shot sleep during sleep jump -> skipped, never sudden-sleep on wake
    let onceSleep = ScheduleRule(
        id: "bedtime",
        enabled: true,
        timeZoneID: "UTC",
        kind: .once,
        action: .sleepNow,
        startHour: nil,
        startMinute: nil,
        endHour: nil,
        endMinute: nil,
        onceEpoch: 1_798_300_000,
        intervalSeconds: nil,
        lastScheduledEpoch: nil
    )
    out = eng.evaluate(rules: [onceSleep], monotonicNow: 5000, wallNow: 1_798_303_600, previousWallNow: 1_798_299_000) { alivePIDs.contains($0) }
    check(out.triggeredOneShots.isEmpty, "missed one-shot not triggered")
    check(out.skippedMissed == ["bedtime:missed_skipped"], "missed one-shot recorded")

    print("PASS scheduler 4 scenarios")
    return 0
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--self-test" {
    exit(runSelfTest())
} else {
    fputs("Usage: lidfox-sched --self-test\n", stderr)
    exit(2)
}
