import SwiftUI
import AppKit
import IOKit
import ServiceManagement

struct LidFoxExplainSnapshot: Decodable {
    let decision: String
    let reason: String
    let powerSource: String
    let batteryPct: Int
    let lidClosed: String
    let thermalState: String
    let paused: Bool
    let displayMode: String
    let displayKeepAwake: Bool
    let deepSaveEnabled: Bool
    let deepSaveActive: Bool
    let deepSaveActual: Bool
    let deepSaveThreshold: Int
    let lowBatteryThreshold: Int
    let activeSleepEnabled: Bool
    let nextTransition: String
}

struct LidFoxDoctorReport: Decodable {
    let daemonStatus: String?
    let healthy: Bool
    let status: String
    let checks: [String: String]
    let conflicts: String
    let externalAssertions: String
}

struct LidFoxStatusThresholds: Decodable {
    let source: String?
    let displayMode: String
    let deepSaveThreshold: Int
    let lowBatteryThreshold: Int
    let configHealth: String?
}

struct LidFoxStatusSnapshot: Decodable {
    let paused: Bool
    let policy: String
    let deepSave: String
    let configured: LidFoxStatusThresholds
    let effective: LidFoxStatusThresholds
}

struct EditableConfig: Codable, Equatable {
    var sleepThreshold: Int = 20
    var deepSaveThreshold: Int = 20
    var batteryHysteresis: Int = 2
    var displayMode: String = "always-on"
    var enableDeepSave: Bool = true
    var enableActiveSleep: Bool = true
    var checkInterval: Int = 5
    var sleepGraceSeconds: Int = 10
    var thermalThreshold: Int = 2
    var thermalResumeThreshold: Int = 1
}

struct SavedProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var config: EditableConfig
}

enum MenuTab: String, CaseIterable, Identifiable {
    case overview
    case settings
    case diagnostics
    var id: String { rawValue }

    func title(zh: Bool) -> String {
        switch self {
        case .overview: return zh ? "概览" : "Overview"
        case .settings: return zh ? "配置" : "Settings"
        case .diagnostics: return zh ? "诊断" : "Doctor"
        }
    }
}

final class MenuAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
    }
}

enum FoxMenuIcon {
    static func image(awake: Bool, paused: Bool, deepSave: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            let alpha: CGFloat = (paused || !awake) ? 0.45 : 1.0
            let color = NSColor.labelColor.withAlphaComponent(alpha)
            color.setStroke()
            color.setFill()

            // Minimalist twin fox-ear chevrons above a closed lid bar (matching AppIcon)
            let leftEar = NSBezierPath()
            leftEar.lineWidth = 2.0
            leftEar.lineCapStyle = .round
            leftEar.lineJoinStyle = .round
            leftEar.move(to: NSPoint(x: 3.4, y: 7.4))
            leftEar.line(to: NSPoint(x: 5.5, y: 14.0))
            leftEar.line(to: NSPoint(x: 8.2, y: 10.2))
            leftEar.stroke()

            let rightEar = NSBezierPath()
            rightEar.lineWidth = 2.0
            rightEar.lineCapStyle = .round
            rightEar.lineJoinStyle = .round
            rightEar.move(to: NSPoint(x: 11.8, y: 10.2))
            rightEar.line(to: NSPoint(x: 14.5, y: 14.0))
            rightEar.line(to: NSPoint(x: 16.6, y: 7.4))
            rightEar.stroke()

            let lidBar = NSBezierPath(roundedRect: NSRect(x: 3.4, y: 3.4, width: 13.2, height: 2.1), xRadius: 1.05, yRadius: 1.05)
            lidBar.fill()

            if awake && !paused && deepSave {
                let dot = NSBezierPath(ovalIn: NSRect(x: 16.4, y: 13.4, width: 2.0, height: 2.0))
                dot.fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

@MainActor
final class LidFoxViewModel: ObservableObject {
    @Published var snapshot: LidFoxExplainSnapshot?
    @Published var statusReport: LidFoxStatusSnapshot?
    @Published var doctor: LidFoxDoctorReport?
    @Published var draft = EditableConfig()
    @Published var savedConfig = EditableConfig()
    @Published var savedProfiles: [SavedProfile] = []
    @Published var lastError: String?
    @Published var actionMessage: String?
    @Published var lastRefreshedAt: Date?
    @Published var isBusy = false
    @Published var invalidFields: Set<String> = []
    @Published var syncNonce = 0
    @Published var lockOnLidClose: Bool = (UserDefaults.standard.object(forKey: "lidfox_lock_on_lid_close") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(lockOnLidClose, forKey: "lidfox_lock_on_lid_close") }
    }
    @Published var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval)
    @Published var launchAtLoginRequiresApproval: Bool = (SMAppService.mainApp.status == .requiresApproval)

    private var timer: Timer?
    private var isRefreshing = false
    private var hasLoadedConfigOnce = false
    private let lidStateMachine = LidLockStateMachine()
    private var lidMonitor: LidMonitor?
    private let cliPath = "/Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox"
    private let configPath = "/Library/PrivilegedHelperTools/org.lidfox.daemon/config.conf"
    private let profilesKey = "lidfox_custom_profiles"

    init() {
        loadSavedProfiles()
        if UserDefaults.standard.object(forKey: "lidfox_launch_at_login_pref") == nil {
            if SMAppService.mainApp.status != .enabled {
                do {
                    try SMAppService.mainApp.register()
                    UserDefaults.standard.set(true, forKey: "lidfox_launch_at_login_pref")
                } catch {
                    // Leave preference unset if initial registration failed so it can retry.
                }
            } else {
                UserDefaults.standard.set(true, forKey: "lidfox_launch_at_login_pref")
            }
            syncLaunchAtLoginStatus()
        }
        let monitor = LidMonitor(
            onInitialState: { [weak self] closed in
                self?.lidStateMachine.initialize(closed: closed)
            },
            onLidStateChanged: { [weak self] closed in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.lidStateMachine.receiveIOKit(closed: closed, lockEnabled: self.lockOnLidClose) {
                        self.lockScreenNow()
                    }
                }
            }
        )
        monitor.start()
        self.lidMonitor = monitor
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    enum DaemonState {
        case running
        case awaitingHeartbeat
        case stale
        case stopped
        case unknown
    }

    var hasUnsavedChanges: Bool { draft != savedConfig }
    var daemonState: DaemonState {
        guard let doc = doctor else { return .unknown }
        switch doc.daemonStatus {
        case "RUNNING": return .running
        case "AWAITING_HEARTBEAT": return .awaitingHeartbeat
        case "STALE": return .stale
        case "STOPPED": return .stopped
        case nil: return doc.checks["daemon"] == "ok" ? .running : .unknown
        default: return .unknown
        }
    }
    var isDaemonRunning: Bool { daemonState == .running }

    var livePaused: Bool {
        if isDaemonRunning, let st = statusReport { return st.paused }
        return snapshot?.paused ?? false
    }

    var liveDeepSaveActive: Bool {
        if isDaemonRunning, let st = statusReport { return st.deepSave == "active" }
        return snapshot?.deepSaveActual ?? false
    }

    func liveDecision(for s: LidFoxExplainSnapshot) -> String {
        guard isDaemonRunning, let st = statusReport else { return s.decision }
        switch st.policy {
        case "thermal_protection": return "THERMAL_THROTTLE"
        case "low_battery": return s.activeSleepEnabled ? "LOW_BATTERY_SLEEP" : "ALLOW_SLEEP"
        case "battery_ok", "ac_power": return "KEEP_AWAKE"
        default: return s.decision
        }
    }

    func discardDraft() {
        if draft != savedConfig {
            draft = savedConfig
        }
        invalidFields.removeAll()
        syncNonce += 1
        actionMessage = nil
    }

    func resetDraft() {
        draft = savedConfig
        invalidFields.removeAll()
        syncNonce += 1
        actionMessage = nil
    }

    func saveCurrentAsProfile(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "配置 \(savedProfiles.count + 1)" : trimmed
        savedProfiles.append(SavedProfile(id: UUID(), name: finalName, config: draft))
        persistProfiles()
    }

    func applySavedProfile(_ profile: SavedProfile) {
        draft = profile.config
        invalidFields.removeAll()
        syncNonce += 1
    }

    func renameSavedProfile(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = savedProfiles.firstIndex(where: { $0.id == id }) else { return }
        savedProfiles[idx].name = trimmed
        persistProfiles()
    }

    func deleteSavedProfile(id: UUID) {
        savedProfiles.removeAll { $0.id == id }
        persistProfiles()
    }

    private func loadSavedProfiles() {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let decoded = try? JSONDecoder().decode([SavedProfile].self, from: data) else { return }
        savedProfiles = decoded
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(savedProfiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }

    private typealias LockScreenFn = @convention(c) () -> Void
    private static let lockScreenFn: LockScreenFn? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let sym = dlsym(handle, "SACLockScreenImmediate") else {
            return nil
        }
        return unsafeBitCast(sym, to: LockScreenFn.self)
    }()

    @discardableResult
    func lockScreenNow(manual: Bool = false) -> Bool {
        guard let fn = Self.lockScreenFn else {
            let zh = (UserDefaults.standard.string(forKey: "lidfox_lang") ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh" : "en")) == "zh"
            setActionMessage(zh ? "锁屏失败：无法调用系统锁屏接口" : "Screen lock failed: system lock unavailable")
            return false
        }
        fn()
        verifyScreenLockedSoon(manual: manual)
        return true
    }

    private func verifyScreenLockedSoon(manual: Bool) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self else { return }
            guard manual || self.lidStateMachine.currentLidClosed == true else { return }
            let dict = CGSessionCopyCurrentDictionary() as? [String: Any]
            let locked = (dict?["CGSSessionScreenIsLocked"] as? Bool == true)
                || (dict?["CGSSessionScreenIsLocked"] as? Int == 1)
            if !locked {
                let zh = (UserDefaults.standard.string(forKey: "lidfox_lang") ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh" : "en")) == "zh"
                self.setActionMessage(zh ? "已发送锁屏请求，但未确认系统已锁定" : "Lock requested, but screen lock could not be confirmed")
            }
        }
    }

    func refresh() {
        guard !isRefreshing else { return }
        guard FileManager.default.isExecutableFile(atPath: cliPath) else {
            snapshot = nil
            statusReport = nil
            doctor = nil
            lastError = "LidFox 守护程序尚未安装"
            return
        }
        isRefreshing = true
        let pollSeq = lidStateMachine.beginAsyncPoll()
        let exe = cliPath
        let cfgPath = configPath
        Task.detached(priority: .utility) {
            let snapRes = Self.fetchJSON(executable: exe, arguments: ["explain", "--json"], as: LidFoxExplainSnapshot.self)
            let stRes = Self.fetchJSON(executable: exe, arguments: ["status", "--json"], as: LidFoxStatusSnapshot.self)
            let docRes = Self.fetchJSON(executable: exe, arguments: ["doctor", "--json"], as: LidFoxDoctorReport.self)
            let parsedCfg = Self.readConfigFile(cfgPath)
            await MainActor.run {
                self.isRefreshing = false
                switch snapRes {
                case .success(let snap):
                    self.snapshot = snap
                    self.lastError = nil
                    self.lastRefreshedAt = Date()
                    self.lidStateMachine.receivePoll(
                        LidReading(cliValue: snap.lidClosed),
                        pollSeq: pollSeq,
                        lockEnabled: self.lockOnLidClose
                    ) {
                        self.lockScreenNow()
                    }
                case .failure(let err):
                    self.snapshot = nil
                    self.lastError = err.localizedDescription
                }
                switch stRes {
                case .success(let st):
                    self.statusReport = st
                case .failure:
                    self.statusReport = nil
                }
                switch docRes {
                case .success(let doc):
                    self.doctor = doc
                case .failure:
                    self.doctor = nil
                }
                self.syncLaunchAtLoginStatus()
                if let cfg = parsedCfg {
                    let unchangedBefore = (self.draft == self.savedConfig)
                    self.savedConfig = cfg
                    if !self.hasLoadedConfigOnce || unchangedBefore {
                        self.draft = cfg
                        self.hasLoadedConfigOnce = true
                    }
                }
            }
        }
    }

    func applyPreset(_ name: String) {
        switch name {
        case "daily":
            draft.displayMode = "always-on"
            draft.deepSaveThreshold = 20
            draft.sleepThreshold = 20
            draft.enableDeepSave = true
            draft.enableActiveSleep = true
        case "remote":
            draft.displayMode = "always-on"
            draft.deepSaveThreshold = 35
            draft.sleepThreshold = 20
            draft.enableDeepSave = true
            draft.enableActiveSleep = true
        case "saver":
            draft.displayMode = "system"
            draft.deepSaveThreshold = 50
            draft.sleepThreshold = 25
            draft.enableDeepSave = true
            draft.enableActiveSleep = true
        case "server":
            draft.displayMode = "always-on"
            draft.deepSaveThreshold = 15
            draft.sleepThreshold = 10
            draft.enableDeepSave = true
            draft.enableActiveSleep = false
        case "endurance":
            draft.displayMode = "lid-off"
            draft.deepSaveThreshold = 100
            draft.sleepThreshold = 100
            draft.enableDeepSave = true
            draft.enableActiveSleep = true
        default:
            break
        }
        invalidFields.removeAll()
        syncNonce += 1
    }

    func saveDraftConfig() {
        var cfg = draft
        let resumeVal: Int
        if cfg.thermalThreshold == 0 {
            resumeVal = cfg.thermalResumeThreshold
        } else if cfg.thermalResumeThreshold < cfg.thermalThreshold {
            resumeVal = cfg.thermalResumeThreshold
        } else {
            resumeVal = max(0, cfg.thermalThreshold - 1)
        }
        cfg.thermalResumeThreshold = resumeVal
        let updates: [(String, String)] = [
            ("LOW_BATTERY_THRESHOLD", "\(cfg.sleepThreshold)"),
            ("DEEP_SAVE_THRESHOLD", "\(cfg.deepSaveThreshold)"),
            ("BATTERY_HYSTERESIS", "\(cfg.batteryHysteresis)"),
            ("DISPLAY_MODE", cfg.displayMode),
            ("ENABLE_DEEP_SAVE", cfg.enableDeepSave ? "1" : "0"),
            ("ENABLE_ACTIVE_SLEEP", cfg.enableActiveSleep ? "1" : "0"),
            ("CHECK_INTERVAL", "\(cfg.checkInterval)"),
            ("SLEEP_GRACE_SECONDS", "\(cfg.sleepGraceSeconds)"),
            ("THERMAL_THRESHOLD", "\(cfg.thermalThreshold)"),
            ("THERMAL_RESUME_THRESHOLD", "\(resumeVal)")
        ]
        runAdminShell(Self.atomicConfigScript(configPath: configPath, cliPath: cliPath, updates: updates), label: "配置已保存并生效") {
            self.draft = cfg
            self.savedConfig = cfg
        }
    }

    func runUserDisplayAction(_ subcmd: String, label: String) {
        let exe = cliPath
        isBusy = true
        actionMessage = nil
        Task.detached(priority: .userInitiated) {
            let (code, err) = Self.runProcess(executable: exe, arguments: ["display", subcmd])
            await MainActor.run {
                self.isBusy = false
                self.setActionMessage((code == 0) ? "已执行：\(label)" : "执行失败：\(err)")
                self.refresh()
            }
        }
    }

    func togglePause(currentlyPaused: Bool) {
        let sub = currentlyPaused ? "resume" : "pause"
        runAdminShell("\(cliPath) \(sub)", label: currentlyPaused ? "已恢复守护" : "已暂停守护")
    }

    private var isChineseLang: Bool {
        (UserDefaults.standard.string(forKey: "lidfox_lang") ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh" : "en")) == "zh"
    }

    private func msg(_ zhText: String, _ enText: String) -> String {
        isChineseLang ? zhText : enText
    }

    private func syncLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled || status == .requiresApproval)
        launchAtLoginRequiresApproval = (status == .requiresApproval)
    }

    func activateTravelMode() {
        runAdminShell("\(cliPath) travel", label: msg("已进入携带模式，下次开盖自动恢复", "Travel mode enabled; resumes on next lid open"))
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "lidfox_launch_at_login_pref")
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            setActionMessage(msg("登录自启设置失败：\(error.localizedDescription)", "Launch at Login failed: \(error.localizedDescription)"))
        }
        syncLaunchAtLoginStatus()
        if launchAtLoginRequiresApproval {
            setActionMessage(msg("请在「系统设置 → 登录项」中允许 LidFox 自启", "Allow LidFox in System Settings → Login Items"))
        }
    }

    func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func exportDiagnostics() {
        let exe = cliPath
        isBusy = true
        Task.detached(priority: .userInitiated) {
            let (code, stdout, stderr) = Self.runProcessWithOutput(executable: exe, arguments: ["doctor", "--export"])
            await MainActor.run {
                self.isBusy = false
                guard code == 0 && !stdout.isEmpty else {
                    let detail = stderr.isEmpty ? "exit \(code)" : stderr
                    self.setActionMessage(self.msg("导出失败：\(detail)", "Export failed: \(detail)"))
                    return
                }
                NSApp.activate(ignoringOtherApps: true)
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "lidfox-diagnostic.txt"
                panel.canCreateDirectories = true
                if panel.runModal() == .OK, let url = panel.url {
                    do {
                        try stdout.write(to: url, atomically: true, encoding: .utf8)
                        self.setActionMessage(self.msg("诊断报告已保存至 \(url.lastPathComponent)", "Saved diagnostics to \(url.lastPathComponent)"))
                    } catch {
                        self.setActionMessage(self.msg("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)"))
                    }
                }
            }
        }
    }

    func uninstallLidFox() {
        try? SMAppService.mainApp.unregister()
        UserDefaults.standard.removeObject(forKey: "lidfox_launch_at_login_pref")
        syncLaunchAtLoginStatus()
        runAdminShell("\(cliPath) uninstall", label: msg("LidFox 已卸载并恢复原始电源设置", "LidFox uninstalled and power settings restored")) {
            self.snapshot = nil
            self.statusReport = nil
            self.doctor = nil
        }
    }

    func setDisplayModeQuick(_ mode: String) {
        let cmd = Self.atomicConfigScript(configPath: configPath, cliPath: cliPath, updates: [("DISPLAY_MODE", mode)])
        runAdminShell(cmd, label: "显示模式已切换为 \(mode)") {
            self.draft.displayMode = mode
            self.savedConfig.displayMode = mode
        }
    }

    private static func atomicConfigScript(configPath: String, cliPath: String, updates: [(String, String)]) -> String {
        var lines: [String] = [
            "set -e",
            "cfg='\(configPath)'",
            "tmp=$(mktemp \"${cfg}.tmp.XXXXXX\")",
            "trap 'rm -f \"$tmp\" \"$tmp.next\"' EXIT",
            "if [ -f \"$cfg\" ]; then cp -p \"$cfg\" \"$tmp\"; else : > \"$tmp\"; fi"
        ]
        for (k, v) in updates {
            lines.append("awk -v k='\(k)' -v v='\(v)' 'BEGIN{done=0} $0 ~ \"^[[:space:]]*\"k\"[[:space:]]*=\" {if(!done){print k\"=\"v; done=1} next} {print} END{if(!done) print k\"=\"v}' \"$tmp\" > \"$tmp.next\"")
            lines.append("mv -f \"$tmp.next\" \"$tmp\"")
        }
        lines.append("'\(cliPath)' validate \"$tmp\"")
        lines.append("chmod 644 \"$tmp\"")
        lines.append("mv -f \"$tmp\" \"$cfg\"")
        lines.append("trap - EXIT")
        return lines.joined(separator: "\n")
    }

    func openLog(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    private func runAdminShell(_ shellCmd: String, label: String, onSuccess: (@MainActor () -> Void)? = nil) {
        isBusy = true
        actionMessage = nil
        let escaped = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let scriptSource = "do shell script \"\(escaped)\" with administrator privileges"
        Task.detached(priority: .userInitiated) {
            var errorDict: NSDictionary?
            let script = NSAppleScript(source: scriptSource)
            let ok = script?.executeAndReturnError(&errorDict) != nil
            let errNum = errorDict?[NSAppleScript.errorNumber] as? Int
            let rawBrief = errorDict?[NSAppleScript.errorBriefMessage] as? String
            let appLang = UserDefaults.standard.string(forKey: "lidfox_lang") ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh" : "en")
            let isChinese = (appLang == "zh")
            let errMsg: String
            if errNum == -128 || rawBrief == "User canceled." {
                errMsg = isChinese ? "已取消管理员授权" : "Authorization canceled"
            } else {
                errMsg = rawBrief ?? (isChinese ? "操作失败或需要管理员权限" : "Administrator authorization required")
            }
            await MainActor.run {
                self.isBusy = false
                if ok {
                    onSuccess?()
                    self.setActionMessage(label)
                } else {
                    self.setActionMessage(errMsg)
                }
                self.refresh()
            }
        }
    }

    private func setActionMessage(_ msg: String) {
        actionMessage = msg
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self.actionMessage == msg {
                self.actionMessage = nil
            }
        }
    }

    nonisolated private static func readConfigFile(_ path: String) -> EditableConfig? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var cfg = EditableConfig()
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first?.trimmingCharacters(in: .whitespaces) ?? ""
            if line.isEmpty { continue }
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let k = parts[0].trimmingCharacters(in: .whitespaces)
            let v = parts[1].trimmingCharacters(in: .whitespaces)
            switch k {
            case "LOW_BATTERY_THRESHOLD": if let n = Int(v) { cfg.sleepThreshold = n }
            case "DEEP_SAVE_THRESHOLD": if let n = Int(v) { cfg.deepSaveThreshold = n }
            case "BATTERY_HYSTERESIS": if let n = Int(v) { cfg.batteryHysteresis = n }
            case "DISPLAY_MODE": cfg.displayMode = v
            case "ENABLE_DEEP_SAVE": cfg.enableDeepSave = (v == "1")
            case "ENABLE_ACTIVE_SLEEP": cfg.enableActiveSleep = (v == "1")
            case "CHECK_INTERVAL": if let n = Int(v) { cfg.checkInterval = n }
            case "SLEEP_GRACE_SECONDS": if let n = Int(v) { cfg.sleepGraceSeconds = n }
            case "THERMAL_THRESHOLD": if let n = Int(v) { cfg.thermalThreshold = n }
            case "THERMAL_RESUME_THRESHOLD": if let n = Int(v) { cfg.thermalResumeThreshold = n }
            default: break
            }
        }
        return cfg
    }

    nonisolated private static func runProcessWithOutput(executable: String, arguments: [String]) -> (Int32, String, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let outText = String(data: outData, encoding: .utf8) ?? ""
            let errText = String(data: errData, encoding: .utf8) ?? ""
            return (proc.terminationStatus, outText, errText.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (1, "", error.localizedDescription)
        }
    }

    nonisolated private static func runProcess(executable: String, arguments: [String]) -> (Int32, String) {
        let (code, _, errText) = runProcessWithOutput(executable: executable, arguments: arguments)
        return (code, errText)
    }

    nonisolated private static func fetchJSON<T: Decodable>(executable: String, arguments: [String], as type: T.Type) -> Result<T, Error> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            if let decoded = try? JSONDecoder().decode(T.self, from: data) {
                return .success(decoded)
            }
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return .failure(NSError(domain: "LidFoxMenu", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errText.isEmpty ? "CLI 退出码 \(proc.terminationStatus)" : errText]))
        } catch {
            return .failure(error)
        }
    }
}

@main
struct LidFoxMenuApp: App {
    @NSApplicationDelegateAdaptor(MenuAppDelegate.self) var appDelegate
    @StateObject private var vm = LidFoxViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(vm: vm)
        } label: {
            Image(nsImage: statusImage)
        }
        .menuBarExtraStyle(.window)
    }

    private var statusImage: NSImage {
        guard let s = vm.snapshot, vm.isDaemonRunning else {
            return FoxMenuIcon.image(awake: false, paused: false, deepSave: false)
        }
        return FoxMenuIcon.image(
            awake: vm.liveDecision(for: s) == "KEEP_AWAKE",
            paused: vm.livePaused,
            deepSave: vm.liveDeepSaveActive
        )
    }
}

struct PopoverContentView: View {
    @ObservedObject var vm: LidFoxViewModel
    @State private var tab: MenuTab = .overview
    @State private var showSaveProfilePopover = false
    @State private var newProfileName = ""
    @State private var renamingProfile: SavedProfile?
    @State private var renameText = ""
    @State private var showAdvancedSettings = false
    @State private var showUninstallConfirm = false
    @AppStorage("lidfox_lang") private var lang: String = (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh" : "en")

    private var zh: Bool { lang == "zh" }
    private func t(_ c: String, _ e: String) -> String { zh ? c : e }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerView

            Picker("", selection: Binding(
                get: { tab },
                set: { newTab in
                    tab = newTab
                    if newTab != .settings { vm.discardDraft() }
                }
            )) {
                ForEach(MenuTab.allCases) { item in
                    Text(item.title(zh: zh)).tag(item)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch tab {
                case .overview:
                    VStack(alignment: .leading, spacing: 12) {
                        overviewTab
                        Spacer(minLength: 0)
                    }
                case .settings:
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 10) {
                            settingsTab
                        }
                    }
                case .diagnostics:
                    VStack(alignment: .leading, spacing: 12) {
                        diagnosticsTab
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 238, alignment: .topLeading)
            .transaction { $0.animation = nil }

            if let msg = vm.actionMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Divider()

            HStack {
                Text("v1.5.0")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(t("退出", "Quit")) { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial)
        .onDisappear {
            vm.discardDraft()
        }
    }

    private var headerView: some View {
        HStack {
            Text("LidFox")
                .font(.headline)
            if let s = vm.snapshot {
                Text(badgeTitle(s))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor(s).opacity(0.16), in: Capsule())
                    .foregroundStyle(badgeColor(s))
            }
            Spacer()
            Button(zh ? "EN" : "中") {
                lang = zh ? "en" : "zh"
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help(t("Switch to English", "切换为中文"))

            Button {
                vm.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(t("刷新状态", "Refresh"))
        }
    }

    @ViewBuilder
    private var overviewTab: some View {
        if let s = vm.snapshot {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(
                        s.powerSource == "AC" ? t("交流电源", "AC Power") : t("电池供电", "Battery Power"),
                        systemImage: s.powerSource == "AC" ? "powerplug.fill" : "battery.75"
                    )
                    Spacer()
                    Text("\(s.batteryPct)% · \(t("合盖", "Lid")): \(s.lidClosed == "Yes" ? t("是", "Closed") : t("否", "Open"))")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)

                let effDeep = vm.daemonState == .running ? (vm.statusReport?.effective.deepSaveThreshold ?? s.deepSaveThreshold) : s.deepSaveThreshold
                let effSleep = vm.daemonState == .running ? (vm.statusReport?.effective.lowBatteryThreshold ?? s.lowBatteryThreshold) : s.lowBatteryThreshold
                let effDecision = vm.liveDecision(for: s)
                let effPaused = vm.livePaused

                HStack {
                    Text("\(t("热压力", "Thermal")): \(thermalLabel(s.thermalState))")
                    Spacer()
                    Text("\(t("节能", "Deep")) \(effDeep)% · \(t("休眠", "Sleep")) \(effSleep)%")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if vm.statusReport?.configured.configHealth == "invalid" {
                    Text(t("配置文件有误，守护继续沿用上次有效配置", "Config invalid; daemon keeping last valid settings"))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                if vm.daemonState == .running {
                    Text("\(t("下一步", "Next")): \(nextTransitionText(s, decision: effDecision, paused: effPaused, deepThreshold: effDeep, sleepThreshold: effSleep))")
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.top, 2)
                } else {
                    Text("\(t("预计策略", "Simulated")): \(nextTransitionText(s, decision: effDecision, paused: effPaused, deepThreshold: effDeep, sleepThreshold: effSleep))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            )

            VStack(alignment: .leading, spacing: 6) {
                let effDisplayMode = vm.daemonState == .running ? (vm.statusReport?.effective.displayMode ?? s.displayMode) : s.displayMode
                let effKeepAwake: Bool = {
                    if vm.daemonState == .running {
                        guard !vm.livePaused && vm.liveDecision(for: s) == "KEEP_AWAKE" else { return false }
                        return effDisplayMode == "always-on" || (effDisplayMode == "lid-off" && s.lidClosed != "Yes")
                    }
                    return s.displayKeepAwake
                }()
                let pendingDisplaySync = vm.daemonState == .running
                    && vm.statusReport != nil
                    && vm.statusReport?.configured.displayMode != effDisplayMode

                HStack {
                    Text(t("显示器策略", "Display Policy"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    if pendingDisplaySync {
                        Text(t("待同步", "Syncing"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Text(effKeepAwake ? t("屏幕保持唤醒", "Display kept awake") : t("允许系统熄屏", "System display sleep"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    modeButton(t("常亮", "Always On"), mode: "always-on", current: effDisplayMode)
                    modeButton(t("跟随系统", "System"), mode: "system", current: effDisplayMode)
                    modeButton(t("合盖熄屏", "Lid Off"), mode: "lid-off", current: effDisplayMode)
                }
            }

            HStack(spacing: 5) {
                Button(vm.livePaused ? t("恢复", "Resume") : t("暂停", "Pause")) {
                    vm.togglePause(currentlyPaused: vm.livePaused)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isBusy)

                Button(t("携带", "Travel")) {
                    vm.activateTravelMode()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isBusy)
                .help(t("立即释放防休眠方便放包携带，下次开盖自动恢复保活", "Release keep-awake for travel; automatically resumes when lid opens"))

                Button(t("熄屏", "Off")) {
                    vm.runUserDisplayAction("off", label: t("熄屏", "Display Off"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isBusy)

                Button(t("唤醒", "Wake")) {
                    vm.runUserDisplayAction("wake", label: t("唤醒屏幕", "Wake Display"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isBusy)

                Button(t("锁屏", "Lock")) {
                    vm.lockScreenNow(manual: true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("l", modifiers: .command)
                .help(t("立即锁屏 (⌘L / 系统快捷键 ⌃⌘Q)", "Lock screen now (⌘L / macOS ⌃⌘Q)"))
            }
        } else {
            Text(vm.lastError ?? t("正在读取状态...", "Loading status..."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var settingsTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(t("预设:", "Presets:"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        Button(t("日常", "Daily")) { vm.applyPreset("daily") }.controlSize(.mini).buttonStyle(.bordered)
                        Button(t("远程", "Remote")) { vm.applyPreset("remote") }.controlSize(.mini).buttonStyle(.bordered)
                        Button(t("省电", "Saver")) { vm.applyPreset("saver") }.controlSize(.mini).buttonStyle(.bordered)
                        Button(t("长续航", "Battery")) { vm.applyPreset("endurance") }.controlSize(.mini).buttonStyle(.bordered)
                        Button(t("服务器", "Server")) { vm.applyPreset("server") }.controlSize(.mini).buttonStyle(.bordered)
                    }
                }
                Menu {
                    if vm.savedProfiles.isEmpty {
                        Text(t("暂无自定义方案", "No saved profiles"))
                    } else {
                        ForEach(vm.savedProfiles) { p in
                            Menu(p.name) {
                                Button(t("载入此方案", "Load")) { vm.applySavedProfile(p) }
                                Button(t("重命名…", "Rename…")) {
                                    renamingProfile = p
                                    renameText = p.name
                                }
                                Divider()
                                Button(t("删除", "Delete"), role: .destructive) { vm.deleteSavedProfile(id: p.id) }
                            }
                        }
                        Divider()
                    }
                    Button(t("+ 存为新方案…", "+ Save Current…")) {
                        newProfileName = t("配置 \(vm.savedProfiles.count + 1)", "Profile \(vm.savedProfiles.count + 1)")
                        showSaveProfilePopover = true
                    }
                } label: {
                    Text(t("方案 ▾", "Profiles"))
                }
                .menuStyle(.borderedButton)
                .controlSize(.mini)
                .fixedSize()
                .popover(isPresented: $showSaveProfilePopover) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(t("保存当前配置为方案", "Save Current as Profile"))
                            .font(.caption.weight(.semibold))
                        TextField(t("方案名称", "Profile Name"), text: $newProfileName)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 170)
                        HStack {
                            Button(t("取消", "Cancel")) { showSaveProfilePopover = false }
                                .controlSize(.small)
                            Spacer()
                            Button(t("保存", "Save")) {
                                vm.saveCurrentAsProfile(name: newProfileName)
                                showSaveProfilePopover = false
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                }
                .popover(item: $renamingProfile) { p in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(t("重命名方案", "Rename Profile"))
                            .font(.caption.weight(.semibold))
                        TextField(t("新名称", "New Name"), text: $renameText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 170)
                        HStack {
                            Button(t("取消", "Cancel")) { renamingProfile = nil }
                                .controlSize(.small)
                            Spacer()
                            Button(t("确定", "OK")) {
                                vm.renameSavedProfile(id: p.id, newName: renameText)
                                renamingProfile = nil
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(t("显示模式", "Display Mode")).font(.caption)
                    SettingHelpButton(text: t(
                        "决定合盖后屏幕怎么处理：\n• 常亮：阻止显示器自动休眠，提高 UU 远程、RustDesk 等远程桌面的连接稳定性（合盖时内置屏背光仍会自动熄灭）\n• 跟随系统：按系统设置自动熄屏，适合纯后台任务\n• 合盖熄屏：开盖常亮、合盖释放屏幕，省电但不适合无外接屏远程",
                        "Controls display behavior:\n• Always On: Prevents display sleep to improve remote desktop stability (lid sensor still turns off built-in backlight)\n• System: Follows macOS display sleep timer\n• Lid Off: Releases display on lid close (not for headless remote)"
                    ))
                    Spacer()
                    Picker("", selection: $vm.draft.displayMode) {
                        Text(t("常亮", "Always On")).tag("always-on")
                        Text(t("跟随系统", "System")).tag("system")
                        Text(t("合盖熄屏", "Lid Off")).tag("lid-off")
                    }
                    .labelsHidden()
                    .font(.caption)
                    .frame(width: 140)
                }

                numericSettingRow(
                    "deep",
                    title: t("深度节能电量 (%)", "Deep Save (%)"),
                    help: t("不插电合盖且电量降到这里时，自动开启系统省电模式来延长续航，同时继续保持联网运行。设得比休眠电量高，就能先省电多撑一会儿。", "On battery with lid closed, turns on Low Power Mode at this level while staying awake. Set higher than Sleep Threshold to save power before sleeping."),
                    value: $vm.draft.deepSaveThreshold, range: 0...100, step: 1
                )
                numericSettingRow(
                    "sleep",
                    title: t("低电量休眠 (%)", "Sleep Threshold (%)"),
                    help: t("不插电且电量降到这里时，停止强制防休眠；如果合着盖，等几秒后让电脑自动休眠，避免电池耗尽。", "On battery, stops keeping the Mac awake at this level and lets it sleep when closed to protect battery life."),
                    value: $vm.draft.sleepThreshold, range: 0...100, step: 1
                )

                HStack {
                    Toggle(t("低电量时自动省电", "Auto Low Power Mode"), isOn: $vm.draft.enableDeepSave)
                        .font(.caption)
                    SettingHelpButton(text: t("到达深度节能电量时自动打开系统低电量模式；插电或开盖后会自动恢复原来的设置。", "Automatically enables macOS Low Power Mode at the Deep Save threshold and restores your original settings on lid open or AC."))
                }

                HStack {
                    Toggle(t("低电量时主动休眠", "Active Sleep on Low Battery"), isOn: $vm.draft.enableActiveSleep)
                        .font(.caption)
                    SettingHelpButton(text: t("到达休眠电量后立即让电脑休眠；关闭后只解除防休眠，由 macOS 自己决定何时休眠。", "Puts the Mac to sleep immediately at the sleep threshold. When off, only releases keep-awake and lets macOS sleep on its own."))
                }

                HStack {
                    Toggle(t("登录时启动 LidFox", "Launch at Login"), isOn: Binding(
                        get: { vm.launchAtLogin },
                        set: { vm.setLaunchAtLogin($0) }
                    ))
                    .font(.caption)
                    SettingHelpButton(text: t("开机登录后自动运行菜单栏应用，确保合盖自动锁屏等桌面功能随时可用。", "Starts LidFox menu bar automatically at login so lid-close screen lock stays active."))
                    if vm.launchAtLoginRequiresApproval {
                        Button(t("去允许", "Allow")) { vm.openLoginItemsSettings() }
                            .buttonStyle(.link)
                            .font(.caption2)
                    }
                }

                HStack {
                    Toggle(t("合盖时自动锁屏", "Lock Screen on Lid Close"), isOn: $vm.lockOnLidClose)
                        .font(.caption)
                    SettingHelpButton(text: t("合盖时自动锁屏（需保持 LidFox 菜单栏运行，立即生效）。接了外接显示器且开启「常亮」时，可防止别人看到桌面内容。", "Automatically locks the screen on lid close (requires LidFox menu bar running; takes effect immediately). Prevents external display privacy leaks."))
                }

                Divider()
                    .padding(.vertical, 1)

                Button {
                    showAdvancedSettings.toggle()
                } label: {
                    HStack {
                        Text(t("高级设置（一般无需修改）", "Advanced Settings"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: showAdvancedSettings ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAdvancedSettings {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(t("过热保护", "Thermal Guard")).font(.caption)
                            SettingHelpButton(text: t("机身温度过高时自动暂停防休眠，等降温后再恢复，防止合盖闷热损伤硬件。默认「严重 (2)」即可。", "Pauses keep-awake if the Mac gets too hot and resumes once cooled. Default Serious (2) is recommended."))
                            Spacer()
                            Picker("", selection: $vm.draft.thermalThreshold) {
                                Text(t("禁用", "Disabled")).tag(0)
                                Text(t("轻度 (1)", "Fair (1)")).tag(1)
                                Text(t("严重 (2)", "Serious (2)")).tag(2)
                                Text(t("危急 (3)", "Critical (3)")).tag(3)
                            }
                            .labelsHidden()
                            .font(.caption)
                            .frame(width: 140)
                        }

                        numericSettingRow(
                            "interval",
                            title: t("巡检间隔 (秒)", "Check Interval (s)"),
                            help: t("每隔几秒检查一次电量、合盖和温度状态。默认 5 秒最稳，一般不用改。", "How often (in seconds) LidFox checks battery, lid, and temperature. Default 5s works best."),
                            value: $vm.draft.checkInterval, range: 1...60, step: 1
                        )
                        numericSettingRow(
                            "hysteresis",
                            title: t("电量回差 (%)", "Battery Hysteresis (%)"),
                            help: t("进入低电量/节能严格按设定阈值；电量回升时需高出阈值此百分比才退出保护，防止边缘反复切换（默认 2%）。", "Enters protection at threshold, exits only after rising above threshold + this value (default 2%)."),
                            value: $vm.draft.batteryHysteresis, range: 0...10, step: 1
                        )
                        numericSettingRow(
                            "grace",
                            title: t("休眠宽限期 (秒)", "Sleep Grace (s)"),
                            help: t("刚跌破休眠电量时先等几秒再确认一次，防止电量读数瞬时抖动导致误休眠。默认 10 秒，一般不用改。", "Seconds to wait and re-check before sleeping after hitting low battery, avoiding false triggers. Default 10s."),
                            value: $vm.draft.sleepGraceSeconds, range: 0...600, step: 5
                        )

                        HStack(spacing: 8) {
                            Button(t("导出诊断报告", "Export Diagnostics")) {
                                vm.exportDiagnostics()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(vm.isBusy)

                            Spacer()

                            Button(t("卸载 LidFox", "Uninstall"), role: .destructive) {
                                showUninstallConfirm = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(vm.isBusy)
                            .confirmationDialog(
                                t("确认卸载 LidFox？", "Uninstall LidFox?"),
                                isPresented: $showUninstallConfirm,
                                titleVisibility: .visible
                            ) {
                                Button(t("确认卸载", "Uninstall"), role: .destructive) {
                                    vm.uninstallLidFox()
                                }
                                Button(t("取消", "Cancel"), role: .cancel) {}
                            } message: {
                                Text(t("将移除系统守护进程、应用程序并恢复原始电源设置。", "Removes background daemons, the app, and restores original power settings."))
                            }
                        }
                        .padding(.top, 2)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(7)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            )

            HStack {
                Button(t("重置", "Reset")) { vm.resetDraft() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled((!vm.hasUnsavedChanges && vm.invalidFields.isEmpty) || vm.isBusy)
                Spacer()
                if !vm.invalidFields.isEmpty {
                    Text(t("请输入有效整数", "Enter a valid integer"))
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
                Button(t("保存并应用", "Save & Apply")) { vm.saveDraftConfig() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!vm.hasUnsavedChanges || !vm.invalidFields.isEmpty || vm.isBusy)
            }
        }
    }

    @ViewBuilder
    private var diagnosticsTab: some View {
        if let doc = vm.doctor {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(doctorHeadline(doc))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: doc.status == "healthy" ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(doctorHeadlineColor(doc))
                }
                ForEach(doc.checks.keys.sorted(), id: \.self) { k in
                    HStack {
                        Text(doctorKeyLabel(k))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(doctorValueLabel(doc.checks[k] ?? ""))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(doc.checks[k] == "ok" ? .green : .orange)
                    }
                }
                if !doc.externalAssertions.isEmpty {
                    Text("\(t("外部断言", "External assertions")): \(doc.externalAssertions)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            )

            HStack(spacing: 8) {
                Button(t("主日志", "Daemon Log")) { vm.openLog("/var/log/lidfox.log") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(t("看门狗日志", "Watchdog Log")) { vm.openLog("/var/log/lidfox-watchdog.log") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(t("电量日志", "Battery Log")) { vm.openLog("/var/log/lidfox-battery.log") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        } else {
            Text(t("无法获取诊断结果（守护可能未运行）", "Diagnostics unavailable (daemon may be stopped)"))
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private func modeButton(_ title: String, mode: String, current: String) -> some View {
        let active = (mode == current)
        return Button(title) {
            vm.setDisplayModeQuick(mode)
        }
        .buttonStyle(.bordered)
        .tint(active ? .accentColor : .secondary)
        .controlSize(.small)
        .disabled(vm.isBusy || active)
    }

    private func badgeTitle(_ s: LidFoxExplainSnapshot) -> String {
        switch vm.daemonState {
        case .awaitingHeartbeat:
            return t("等待守护心跳", "Waiting for heartbeat")
        case .stale:
            return t("守护心跳超时", "Heartbeat expired")
        case .stopped:
            return t("守护未运行", "Daemon Stopped")
        case .unknown:
            return vm.lastRefreshedAt == nil ? t("正在检查", "Checking") : t("状态未知", "Status Unknown")
        case .running:
            break
        }
        if vm.livePaused { return t("已暂停", "Paused") }
        switch vm.liveDecision(for: s) {
        case "KEEP_AWAKE": return vm.liveDeepSaveActive ? t("深度节能保活", "Deep Save") : t("保持运行", "Keep Awake")
        case "THERMAL_THROTTLE": return t("过热保护", "Thermal Guard")
        case "LOW_BATTERY_SLEEP": return t("低电量休眠", "Low Battery")
        default: return t("允许休眠", "Allow Sleep")
        }
    }

    private func numericSettingRow(_ key: String, title: String, help: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int) -> some View {
        NumericInputRow(
            fieldKey: key,
            title: title,
            help: help,
            value: value,
            range: range,
            step: step,
            invalidFields: $vm.invalidFields,
            syncNonce: vm.syncNonce
        )
    }

    private func thermalLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "nominal": return t("正常", "Nominal")
        case "fair": return t("轻度", "Fair")
        case "serious": return t("严重", "Serious")
        case "critical": return t("危急", "Critical")
        default: return t("未知", "Unknown")
        }
    }

    private func nextTransitionText(_ s: LidFoxExplainSnapshot, decision: String, paused: Bool, deepThreshold: Int, sleepThreshold: Int) -> String {
        if paused {
            return t("恢复守护后重新评估策略", "Resume to re-evaluate policy")
        }
        if decision == "THERMAL_THROTTLE" {
            return t("温度回落至安全范围后恢复保活", "Cool down to resume keep-awake")
        }
        if s.powerSource == "Battery" && s.batteryPct <= sleepThreshold {
            return t("插电或电量高于 \(sleepThreshold)% 后恢复保活", "AC power or battery > \(sleepThreshold)% -> Keep awake")
        }
        if s.deepSaveEnabled && s.powerSource == "Battery" && s.batteryPct > deepThreshold && deepThreshold > sleepThreshold {
            return t("合盖且电量 ≤ \(deepThreshold)% 时开启深度节能", "Battery <= \(deepThreshold)% (lid closed) -> Deep Save")
        }
        return s.activeSleepEnabled
            ? t("合盖且电量 ≤ \(sleepThreshold)% 时主动休眠", "Battery <= \(sleepThreshold)% (lid closed) -> Active Sleep")
            : t("电量 ≤ \(sleepThreshold)% 时解除防休眠（允许系统休眠）", "Battery <= \(sleepThreshold)% -> Release sleep prevention")
    }

    private func doctorHeadline(_ doc: LidFoxDoctorReport) -> String {
        switch doc.status {
        case "healthy": return t("系统状态健康", "System Healthy")
        case "degraded": return t("存在外部告警", "Degraded")
        default: return t("守护状态异常", "Unhealthy")
        }
    }

    private func doctorHeadlineColor(_ doc: LidFoxDoctorReport) -> Color {
        switch doc.status {
        case "healthy": return .green
        case "degraded": return .orange
        default: return .red
        }
    }

    private func doctorKeyLabel(_ key: String) -> String {
        switch key {
        case "config": return t("配置文件", "Config")
        case "thermalCheck": return t("热压力检测", "Thermal Check")
        case "daemon": return t("主守护进程", "Daemon")
        case "watchdog": return t("独立看门狗", "Watchdog")
        case "conflictingDaemons": return t("冲突服务检查", "Conflicting Daemons")
        case "externalAssertions": return t("外部防休眠断言", "External Assertions")
        default: return key
        }
    }

    private func doctorValueLabel(_ val: String) -> String {
        switch val {
        case "ok": return t("正常", "OK")
        case "warn": return t("警告", "Warn")
        case "fail": return t("异常", "Fail")
        default: return val
        }
    }

    private func badgeColor(_ s: LidFoxExplainSnapshot) -> Color {
        switch vm.daemonState {
        case .stopped, .stale: return .red
        case .unknown, .awaitingHeartbeat: return .orange
        case .running: break
        }
        if vm.livePaused { return .orange }
        switch vm.liveDecision(for: s) {
        case "KEEP_AWAKE": return vm.liveDeepSaveActive ? .green : .blue
        case "THERMAL_THROTTLE": return .red
        default: return .purple
        }
    }
}

struct SettingHelpButton: View {
    let text: String
    @State private var showPopover = false

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showPopover, arrowEdge: .trailing) {
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 230, alignment: .leading)
                .padding(10)
        }
    }
}

struct NumericInputRow: View {
    let fieldKey: String
    let title: String
    let help: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    @Binding var invalidFields: Set<String>
    let syncNonce: Int

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(
        fieldKey: String,
        title: String,
        help: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int,
        invalidFields: Binding<Set<String>>,
        syncNonce: Int
    ) {
        self.fieldKey = fieldKey
        self.title = title
        self.help = help
        self._value = value
        self.range = range
        self.step = step
        self._invalidFields = invalidFields
        self.syncNonce = syncNonce
        self._text = State(initialValue: "\(value.wrappedValue)")
    }

    private var isValidText: Bool {
        NumericInputValidator.parseInteger(text, in: range) != nil
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.caption)
            SettingHelpButton(text: help)
            Spacer()
            TextField("", text: Binding(
                get: { text },
                set: { raw in
                    text = raw
                    if let parsed = NumericInputValidator.parseInteger(raw, in: range) {
                        invalidFields.remove(fieldKey)
                        value = parsed
                    } else {
                        invalidFields.insert(fieldKey)
                    }
                }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.caption.monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: 54)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(!isValidText ? Color.red.opacity(0.85) : Color.clear, lineWidth: 1.5)
            )
            .focused($isFocused)
            .onSubmit { commitText() }
            .task(id: isFocused) {
                if !isFocused { commitText() }
            }
            .task(id: value) {
                if !isFocused {
                    text = "\(value)"
                    invalidFields.remove(fieldKey)
                }
            }
            .task(id: syncNonce) {
                isFocused = false
                text = "\(value)"
                invalidFields.remove(fieldKey)
            }

            Stepper("") {
                isFocused = false
                let next = min(value + step, range.upperBound)
                value = next
                text = "\(next)"
                invalidFields.remove(fieldKey)
            } onDecrement: {
                isFocused = false
                let next = max(value - step, range.lowerBound)
                value = next
                text = "\(next)"
                invalidFields.remove(fieldKey)
            }
            .labelsHidden()
        }
    }

    private func commitText() {
        guard let parsed = NumericInputValidator.parseInteger(text, in: range) else {
            invalidFields.insert(fieldKey)
            return
        }
        value = parsed
        text = "\(parsed)"
        invalidFields.remove(fieldKey)
    }
}

final class LidMonitor {
    private var notifyPort: IONotificationPortRef?
    private var notification: io_object_t = 0
    private var rootDomain: io_service_t = 0
    private var lastClosed: Bool?
    private let onInitialState: (Bool) -> Void
    private let onLidStateChanged: (Bool) -> Void

    init(onInitialState: @escaping (Bool) -> Void, onLidStateChanged: @escaping (Bool) -> Void) {
        self.onInitialState = onInitialState
        self.onLidStateChanged = onLidStateChanged
    }

    func start() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard svc != 0 else { return }
        rootDomain = svc
        if let initial = Self.readClamshell(svc) {
            lastClosed = initial
            onInitialState(initial)
        }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddInterestNotification(
            port,
            svc,
            kIOGeneralInterest,
            { refcon, service, _, _ in
                guard let refcon else { return }
                let monitor = Unmanaged<LidMonitor>.fromOpaque(refcon).takeUnretainedValue()
                monitor.handleInterest(service: service)
            },
            refcon,
            &notification
        )
    }

    private func handleInterest(service: io_service_t) {
        guard let closed = Self.readClamshell(service) else { return }
        if lastClosed != closed {
            lastClosed = closed
            onLidStateChanged(closed)
        }
    }

    private static func readClamshell(_ service: io_service_t) -> Bool? {
        IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    deinit {
        if notification != 0 { IOObjectRelease(notification) }
        if let port = notifyPort { IONotificationPortDestroy(port) }
        if rootDomain != 0 { IOObjectRelease(rootDomain) }
    }
}
