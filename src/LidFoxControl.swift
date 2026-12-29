import Foundation
import Darwin

enum AuthLevel: Int, Comparable {
    case ordinaryUser = 0
    case authorizedUser = 1
    case authorizedClient = 2
    case adminOrPreauthorized = 3

    static func < (lhs: AuthLevel, rhs: AuthLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct CallerIdentity: Codable, Equatable {
    let uid: UInt32
    let isSignedDeveloper: Bool
    let teamID: String?
    let preauthorizedOps: [String]

    var isRoot: Bool { uid == 0 }
}

struct ControlRequest: Codable {
    let apiVersion: Int
    let requestId: String
    let operation: String
    let expectedRevision: Int?
    let parameters: [String: String]?
}

struct ControlResponse: Codable {
    let apiVersion: Int
    let requestId: String
    let revision: Int
    let result: String
    let errorCode: String?
    let message: String?
    let data: [String: String]?
}

struct CachedRequest {
    let callerUID: UInt32
    let operation: String
    let parameters: [String: String]
    let response: ControlResponse
}

final class ControlRouter {
    private(set) var revision: Int
    private var configValues: [String: String]
    private var sessions: [String: Int] = [:]
    private var requestCache: [String: CachedRequest] = [:]
    private let maxSessionDurationSeconds = 86_400

    init(initialRevision: Int = 1, initialConfig: [String: String] = [
        "sleepThreshold": "20",
        "deepSaveThreshold": "20",
        "displayMode": "always-on"
    ]) {
        self.revision = initialRevision
        self.configValues = initialConfig
    }

    func requiredAuth(for operation: String) -> AuthLevel? {
        switch operation {
        case "status.get", "doctor.get", "explain.get", "config.get":
            return .ordinaryUser
        case "logs.get":
            return .authorizedUser
        case "session.start", "session.end":
            return .authorizedClient
        case "config.update", "sleep.now", "shutdown.now", "uninstall", "protection.disable":
            return .adminOrPreauthorized
        default:
            return nil
        }
    }

    private func isAuthorized(caller: CallerIdentity, operation: String, required: AuthLevel) -> Bool {
        if caller.isRoot { return true }
        switch required {
        case .ordinaryUser:
            return true
        case .authorizedUser:
            return caller.isSignedDeveloper || caller.uid == UInt32(getuid())
        case .authorizedClient:
            return caller.isSignedDeveloper || caller.preauthorizedOps.contains(operation)
        case .adminOrPreauthorized:
            return caller.isSignedDeveloper && caller.preauthorizedOps.contains(operation)
        }
    }

    func handle(_ req: ControlRequest, caller: CallerIdentity) -> ControlResponse {
        guard req.apiVersion == 1, !req.requestId.isEmpty else {
            return ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "rejected",
                errorCode: "invalid_argument",
                message: "invalid apiVersion or empty requestId",
                data: nil
            )
        }

        let params = req.parameters ?? [:]
        let cacheKey = "\(caller.uid):\(req.requestId)"

        if let cached = requestCache[cacheKey] {
            if cached.operation == req.operation && cached.parameters == params {
                return cached.response
            }
            return ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "rejected",
                errorCode: "invalid_argument",
                message: "requestId reused with different operation or parameters",
                data: nil
            )
        }

        guard let required = requiredAuth(for: req.operation) else {
            return ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "rejected",
                errorCode: "unsupported",
                message: "unsupported operation: \(req.operation)",
                data: nil
            )
        }

        guard isAuthorized(caller: caller, operation: req.operation, required: required) else {
            return ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "rejected",
                errorCode: "permission_denied",
                message: "operation \(req.operation) requires higher authorization",
                data: nil
            )
        }

        let isWrite = (required >= .authorizedClient || req.operation == "config.update")
        if isWrite {
            guard let expected = req.expectedRevision else {
                return reject(req, code: "invalid_argument", msg: "expectedRevision is required for write operations")
            }
            if expected != revision {
                return ControlResponse(
                    apiVersion: 1,
                    requestId: req.requestId,
                    revision: revision,
                    result: "rejected",
                    errorCode: "revision_conflict",
                    message: "expected revision \(expected) but current is \(revision)",
                    data: nil
                )
            }
        }

        let resp: ControlResponse
        switch req.operation {
        case "status.get", "doctor.get", "explain.get", "logs.get":
            resp = ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "ok",
                errorCode: nil,
                message: nil,
                data: configValues
            )

        case "config.get":
            resp = ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "ok",
                errorCode: nil,
                message: nil,
                data: configValues
            )

        case "config.update":
            var nextConfig = configValues
            if let s = params["sleepThreshold"] {
                guard let v = Int(s), (0...100).contains(v) else {
                    return reject(req, code: "invalid_argument", msg: "sleepThreshold out of range")
                }
                nextConfig["sleepThreshold"] = s
            }
            if let d = params["deepSaveThreshold"] {
                guard let v = Int(d), (0...100).contains(v) else {
                    return reject(req, code: "invalid_argument", msg: "deepSaveThreshold out of range")
                }
                nextConfig["deepSaveThreshold"] = d
            }
            if let m = params["displayMode"] {
                guard ["always-on", "system", "lid-off"].contains(m) else {
                    return reject(req, code: "invalid_argument", msg: "invalid displayMode")
                }
                nextConfig["displayMode"] = m
            }
            configValues = nextConfig
            revision += 1
            resp = ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "applied",
                errorCode: nil,
                message: nil,
                data: configValues
            )

        case "session.start":
            guard let durStr = params["durationSeconds"], let dur = Int(durStr),
                  dur > 0, dur <= maxSessionDurationSeconds else {
                return reject(req, code: "invalid_argument", msg: "durationSeconds must be 1...\(maxSessionDurationSeconds)")
            }
            let sid = params["sessionId"] ?? req.requestId
            sessions[sid] = dur
            revision += 1
            resp = ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "applied",
                errorCode: nil,
                message: nil,
                data: ["sessionId": sid, "durationSeconds": "\(dur)"]
            )

        case "session.end":
            let sid = params["sessionId"] ?? ""
            sessions.removeValue(forKey: sid)
            revision += 1
            resp = ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "applied",
                errorCode: nil,
                message: nil,
                data: ["sessionId": sid]
            )

        default:
            revision += 1
            resp = ControlResponse(
                apiVersion: 1,
                requestId: req.requestId,
                revision: revision,
                result: "accepted",
                errorCode: nil,
                message: nil,
                data: nil
            )
        }

        requestCache[cacheKey] = CachedRequest(
            callerUID: caller.uid,
            operation: req.operation,
            parameters: params,
            response: resp
        )
        return resp
    }

    private func reject(_ req: ControlRequest, code: String, msg: String) -> ControlResponse {
        ControlResponse(
            apiVersion: 1,
            requestId: req.requestId,
            revision: revision,
            result: "rejected",
            errorCode: code,
            message: msg,
            data: nil
        )
    }
}

func encodeResponse(_ resp: ControlResponse) -> Data {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    return (try? enc.encode(resp)) ?? Data("{}".utf8)
}

func runSocketServer(path: String, router: ControlRouter) {
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { fputs("socket failed\n", stderr); exit(1) }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    guard path.utf8.count < maxLen else { fputs("socket path too long\n", stderr); exit(1) }
    _ = path.withCString { cstr in
        strncpy(&addr.sun_path.0, cstr, maxLen - 1)
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let oldMask = umask(0o077)
    let bindRes = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, addrLen)
        }
    }
    umask(oldMask)
    guard bindRes == 0, listen(fd, 8) == 0 else { fputs("bind/listen failed\n", stderr); exit(1) }
    chmod(path, 0o600)
    print("READY")
    fflush(stdout)

    while true {
        let client = accept(fd, nil, nil)
        if client < 0 { continue }

        var peerUID: uid_t = UInt32.max
        var peerGID: gid_t = UInt32.max
        _ = getpeereid(client, &peerUID, &peerGID)

        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while data.count < 65536 {
            let n = read(client, &chunk, chunk.count)
            if n <= 0 { break }
            data.append(contentsOf: chunk[0..<n])
            if data.contains(0x0A) { break }
        }
        if !data.isEmpty {
            let lineData = data.split(separator: 0x0A, maxSplits: 1).first.map { Data($0) } ?? data
            let caller = CallerIdentity(uid: peerUID, isSignedDeveloper: false, teamID: nil, preauthorizedOps: [])
            let out: Data
            if let req = try? JSONDecoder().decode(ControlRequest.self, from: lineData) {
                out = encodeResponse(router.handle(req, caller: caller)) + Data("\n".utf8)
            } else {
                let err = ControlResponse(apiVersion: 1, requestId: "", revision: router.revision, result: "rejected", errorCode: "invalid_argument", message: "malformed JSON", data: nil)
                out = encodeResponse(err) + Data("\n".utf8)
            }
            _ = out.withUnsafeBytes { write(client, $0.baseAddress, out.count) }
        }
        close(client)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let router = ControlRouter()

switch args.first {
case "--handle":
    let allowSim = (ProcessInfo.processInfo.environment["LIDFOX_ALLOW_TEST_IDENTITY"] == "1" || getuid() == 0)
    var callerUID: UInt32 = UInt32(getuid())
    var signed = false
    var preauth: [String] = []
    var i = 1
    while i < args.count {
        switch args[i] {
        case "--uid": i += 1; if allowSim, i < args.count { callerUID = UInt32(args[i]) ?? callerUID }
        case "--signed": if allowSim { signed = true }
        case "--preauth": i += 1; if allowSim, i < args.count { preauth = args[i].split(separator: ",").map(String.init) }
        default: break
        }
        i += 1
    }
    let caller = CallerIdentity(uid: callerUID, isSignedDeveloper: signed, teamID: signed ? "DEVTEAM" : nil, preauthorizedOps: preauth)
    let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    for line in input.split(whereSeparator: \.isNewline) {
        if let req = try? JSONDecoder().decode(ControlRequest.self, from: Data(line.utf8)) {
            let out = encodeResponse(router.handle(req, caller: caller))
            if let s = String(data: out, encoding: .utf8) { print(s) }
        } else {
            let err = ControlResponse(apiVersion: 1, requestId: "", revision: router.revision, result: "rejected", errorCode: "invalid_argument", message: "malformed JSON", data: nil)
            if let s = String(data: encodeResponse(err), encoding: .utf8) { print(s) }
        }
    }

case "--serve":
    guard args.count >= 2 else { exit(2) }
    runSocketServer(path: args[1], router: router)

default:
    fputs("Usage: lidfox-ctl {--handle [--uid N] [--signed] [--preauth op1,op2] | --serve <socket>}\n", stderr)
    exit(2)
}
