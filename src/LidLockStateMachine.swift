import Foundation

enum LidReading: Equatable {
    case open
    case closed
    case unknown

    init(cliValue: String) {
        switch cliValue {
        case "Yes": self = .closed
        case "No": self = .open
        default: self = .unknown
        }
    }
}

enum LockCyclePhase: Equatable {
    case idle
    case pending
    case locking
    case locked
    case failed(attempts: Int)
}

/// Unified lid-close lock state machine shared by IOKit instant notifications and async CLI polls.
final class LidLockStateMachine {
    private(set) var currentLidClosed: Bool?
    private(set) var phase: LockCyclePhase = .idle
    private(set) var eventSeq: UInt64 = 0
    private let maxFailedRetries = 2

    /// Synchronizes initial physical state at startup without triggering a lock if already closed.
    func initialize(closed: Bool) {
        guard currentLidClosed == nil else { return }
        currentLidClosed = closed
        phase = closed ? .locked : .idle
    }

    func beginAsyncPoll() -> UInt64 {
        eventSeq
    }

    func receiveIOKit(closed: Bool, lockEnabled: Bool, lockAction: () -> Bool) {
        eventSeq &+= 1
        apply(reading: closed ? .closed : .open, lockEnabled: lockEnabled, lockAction: lockAction)
    }

    func receivePoll(_ reading: LidReading, pollSeq: UInt64, lockEnabled: Bool, lockAction: () -> Bool) {
        guard reading != .unknown else { return }
        guard pollSeq == eventSeq else { return }
        apply(reading: reading, lockEnabled: lockEnabled, lockAction: lockAction)
    }

    private func apply(reading: LidReading, lockEnabled: Bool, lockAction: () -> Bool) {
        guard reading != .unknown else { return }
        let closed = (reading == .closed)

        if currentLidClosed == nil {
            initialize(closed: closed)
            return
        }

        currentLidClosed = closed
        if !closed {
            phase = .idle
            return
        }

        switch phase {
        case .idle:
            phase = .pending
        case .pending:
            break
        case .locking, .locked:
            return
        case .failed(let attempts):
            if attempts >= maxFailedRetries { return }
        }

        guard lockEnabled else {
            phase = .locked
            return
        }

        let priorAttempts: Int
        if case .failed(let n) = phase {
            priorAttempts = n
        } else {
            priorAttempts = 0
        }

        phase = .locking
        if lockAction() {
            phase = .locked
        } else {
            phase = .failed(attempts: priorAttempts + 1)
        }
    }
}

enum NumericInputValidator {
    static func parseInteger(_ raw: String, in range: ClosedRange<Int>) -> Int? {
        guard !raw.isEmpty,
              raw.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let parsed = Int(raw),
              range.contains(parsed) else {
            return nil
        }
        return parsed
    }
}
