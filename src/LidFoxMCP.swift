import Foundation

struct MCPTool: Encodable {
    let name: String
    let description: String
    let readOnly: Bool
}

let availableTools: [MCPTool] = [
    MCPTool(name: "lidfox_status", description: "Read current LidFox daemon, watchdog, and power status", readOnly: true),
    MCPTool(name: "lidfox_diagnose", description: "Run LidFox doctor diagnostics and assertion conflict checks", readOnly: true),
    MCPTool(name: "lidfox_explain", description: "Explain current policy decision and next transition", readOnly: true),
    MCPTool(name: "lidfox_battery_stats", description: "Summarize segmented battery drain records", readOnly: true),
    MCPTool(name: "lidfox_report", description: "Summarize last closed-lid session power, sleep, and redacted high-load processes", readOnly: true)
]

let forbiddenTools: Set<String> = [
    "lidfox_shutdown", "lidfox_uninstall", "lidfox_disable_protection",
    "shutdown.now", "uninstall", "protection.disable"
]

func runLidFoxCLI(_ args: [String], env: [String: String] = [:]) -> (Int32, String) {
    let exe = ProcessInfo.processInfo.environment["LIDFOX_BIN"] ?? "/Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox"
    let fallback = FileManager.default.currentDirectoryPath + "/src/lidfox"
    let path = FileManager.default.fileExists(atPath: exe) ? exe : fallback

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: path)
    proc.arguments = args
    var mergedEnv = ProcessInfo.processInfo.environment
    for (k, v) in env { mergedEnv[k] = v }
    proc.environment = mergedEnv

    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    do {
        try proc.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        _ = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    } catch {
        return (1, "failed to run lidfox: \(error)")
    }
}

func summarizeBatteryLog(_ path: String) -> [String: Any] {
    guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
        return ["segments": 0, "note": "battery log not found"]
    }
    let lines = content.split(whereSeparator: \.isNewline)
    let recent = lines.suffix(10).map(String.init)
    return ["segments": lines.count, "recent": recent]
}

func jsonString(_ obj: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
          let str = String(data: data, encoding: .utf8) else {
        return "{}"
    }
    return str
}

func handleJSONRPC(_ line: String) -> String? {
    guard let data = line.data(using: .utf8),
          let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let method = req["method"] as? String else {
        return jsonString(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
    }
    let id = req["id"] ?? NSNull()

    switch method {
    case "initialize":
        return jsonString([
            "jsonrpc": "2.0",
            "id": id,
            "result": [
                "protocolVersion": "2024-11-05",
                "serverInfo": ["name": "lidfox-mcp", "version": "1.6.0"],
                "capabilities": ["tools": ["listChanged": false]]
            ]
        ])

    case "notifications/initialized":
        return nil

    case "tools/list":
        let toolList = availableTools.map { t in
            [
                "name": t.name,
                "description": t.description,
                "inputSchema": ["type": "object", "properties": [String: Any]()]
            ] as [String: Any]
        }
        return jsonString(["jsonrpc": "2.0", "id": id, "result": ["tools": toolList]])

    case "tools/call":
        let params = req["params"] as? [String: Any] ?? [:]
        let name = params["name"] as? String ?? ""
        if forbiddenTools.contains(name) {
            return jsonString([
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32001, "message": "permission_denied: \(name) is forbidden via MCP"]
            ])
        }

        let textResult: String
        switch name {
        case "lidfox_status", "lidfox_diagnose", "lidfox_explain", "lidfox_report":
            let subcmd: [String]
            switch name {
            case "lidfox_status": subcmd = ["status", "--json"]
            case "lidfox_diagnose": subcmd = ["doctor", "--json"]
            case "lidfox_report": subcmd = ["report", "--last", "--redact", "--json"]
            default: subcmd = ["explain", "--json"]
            }
            let (code, out) = runLidFoxCLI(subcmd)
            let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: data)) != nil else {
                return jsonString([
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": ["code": -32002, "message": "command failed (exit \(code)) or returned invalid JSON"]
                ])
            }
            if code != 0 && name != "lidfox_diagnose" && name != "lidfox_status" {
                return jsonString([
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": ["code": -32002, "message": "command exited with status \(code)"]
                ])
            }
            textResult = trimmed
        case "lidfox_battery_stats":
            let logPath = ProcessInfo.processInfo.environment["LIDFOX_BATTERY_LOG"] ?? "/var/log/lidfox-battery.log"
            textResult = jsonString(summarizeBatteryLog(logPath))
        default:
            return jsonString([
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32601, "message": "Method or tool not found: \(name)"]
            ])
        }

        return jsonString([
            "jsonrpc": "2.0",
            "id": id,
            "result": [
                "content": [["type": "text", "text": textResult]]
            ]
        ])

    default:
        return jsonString([
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": -32601, "message": "Method not found: \(method)"]
        ])
    }
}

while let line = readLine() {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { continue }
    if let resp = handleJSONRPC(trimmed) {
        print(resp)
        fflush(stdout)
    }
}
