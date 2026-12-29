import SwiftUI
import AppKit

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
    let healthy: Bool
    let status: String
    let checks: [String: String]
    let conflicts: String
    let externalAssertions: String
}

struct EditableConfig: Codable, Equatable {
    var sleepThreshold: Int = 20
    var deepSaveThreshold: Int = 20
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
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // 整体圆角方框 + 居中狐狸剪影（无底部底座线）
            let lidRect = NSRect(x: 2.0, y: 2.5, width: 16.0, height: 13.0)
            let lid = NSBezierPath(roundedRect: lidRect, xRadius: 2.4, yRadius: 2.4)
            lid.lineWidth = 1.4
            lid.stroke()

            let fox = NSBezierPath()
            fox.lineJoinStyle = .round
            fox.lineCapStyle = .round
            fox.move(to: NSPoint(x: 10.0, y: 4.9))   // 下巴尖
            fox.line(to: NSPoint(x: 6.1, y: 8.4))    // 左脸颊
            fox.line(to: NSPoint(x: 5.9, y: 12.8))   // 左耳尖
            fox.line(to: NSPoint(x: 8.3, y: 11.0))   // 左耳内侧
            fox.line(to: NSPoint(x: 11.7, y: 11.0))  // 右耳内侧
            fox.line(to: NSPoint(x: 14.1, y: 12.8))  // 右耳尖
            fox.line(to: NSPoint(x: 13.9, y: 8.4))   // 右脸颊
            fox.close()

            if paused || !awake {
                fox.lineWidth = 1.15
                fox.stroke()
                let sleepEyes = NSBezierPath()
                sleepEyes.lineWidth = 1.05
                sleepEyes.lineCapStyle = .round
                sleepEyes.move(to: NSPoint(x: 7.7, y: 8.8))
                sleepEyes.line(to: NSPoint(x: 9.0, y: 8.8))
                sleepEyes.move(to: NSPoint(x: 11.0, y: 8.8))
                sleepEyes.line(to: NSPoint(x: 12.3, y: 8.8))
                sleepEyes.stroke()
            } else {
                fox.fill()
                if deepSave {
                    let dot = NSBezierPath(ovalIn: NSRect(x: 15.1, y: 12.4, width: 1.8, height: 1.8))
                    dot.fill()
                }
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
    @Published var doctor: LidFoxDoctorReport?
    @Published var draft = EditableConfig()
    @Published var savedConfig = EditableConfig()
    @Published var savedProfiles: [SavedProfile] = []
    @Published var lastError: String?
    @Published var actionMessage: String?
    @Published var lastRefreshedAt: Date?
    @Published var isBusy = false

    private var timer: Timer?
    private var isRefreshing = false
    private var hasLoadedConfigOnce = false
    private let cliPath = "/Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox"
    private let configPath = "/Library/PrivilegedHelperTools/org.lidfox.daemon/config.conf"
    private let profilesKey = "lidfox_custom_profiles"

    init() {
        loadSavedProfiles()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var hasUnsavedChanges: Bool { draft != savedConfig }
    var isDaemonRunning: Bool { doctor?.checks["daemon"] == "ok" }

    func discardDraft() {
        if draft != savedConfig {
            draft = savedConfig
        }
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

    func refresh() {
        guard !isRefreshing else { return }
        guard FileManager.default.isExecutableFile(atPath: cliPath) else {
            snapshot = nil
            doctor = nil
            lastError = "LidFox 守护程序尚未安装"
            return
        }
        isRefreshing = true
        let exe = cliPath
        let cfgPath = configPath
        Task.detached(priority: .utility) {
            let snapRes = Self.fetchJSON(executable: exe, arguments: ["explain", "--json"], as: LidFoxExplainSnapshot.self)
            let docRes = Self.fetchJSON(executable: exe, arguments: ["doctor", "--json"], as: LidFoxDoctorReport.self)
            let parsedCfg = Self.readConfigFile(cfgPath)
            await MainActor.run {
                self.isRefreshing = false
                switch snapRes {
                case .success(let snap):
                    self.snapshot = snap
                    self.lastError = nil
                    self.lastRefreshedAt = Date()
                case .failure(let err):
                    self.snapshot = nil
                    self.lastError = err.localizedDescription
                }
                switch docRes {
                case .success(let doc):
                    self.doctor = doc
                case .failure:
                    self.doctor = nil
                }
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
            draft.displayMode = "system"
            draft.deepSaveThreshold = 20
            draft.sleepThreshold = 20
            draft.enableDeepSave = true
            draft.enableActiveSleep = true
        case "remote":
            draft.displayMode = "lid-off"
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
        default:
            break
        }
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

    nonisolated private static func runProcess(executable: String, arguments: [String]) -> (Int32, String) {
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
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return (proc.terminationStatus, errText.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (1, error.localizedDescription)
        }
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
            awake: s.decision == "KEEP_AWAKE",
            paused: s.paused,
            deepSave: s.deepSaveActual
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
    @AppStorage("lidfox_lang") private var lang: String = (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh" : "en")

    private var zh: Bool { lang == "zh" }
    private func t(_ c: String, _ e: String) -> String { zh ? c : e }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerView

            Picker("", selection: $tab) {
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
            .frame(height: 270, alignment: .topLeading)
            .transaction { $0.animation = nil }

            if let msg = vm.actionMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Divider()

            HStack {
                Text("v1.4.0")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(t("退出界面", "Quit UI")) { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial)
        .onChange(of: tab) { newTab in
            if newTab != .settings { vm.discardDraft() }
        }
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

                HStack {
                    Text("\(t("热压力", "Thermal")): \(thermalLabel(s.thermalState))")
                    Spacer()
                    Text("\(t("节能", "Deep")) \(s.deepSaveThreshold)% · \(t("休眠", "Sleep")) \(s.lowBatteryThreshold)%")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Text("\(t("下一步", "Next")): \(nextTransitionText(s))")
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.85))
                    .padding(.top, 2)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(t("显示器策略", "Display Policy"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(s.displayKeepAwake ? t("屏幕保持唤醒", "Display kept awake") : t("允许系统熄屏", "System display sleep"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    modeButton(t("常亮", "Always On"), mode: "always-on", current: s.displayMode)
                    modeButton(t("跟随系统", "System"), mode: "system", current: s.displayMode)
                    modeButton(t("合盖熄屏", "Lid Off"), mode: "lid-off", current: s.displayMode)
                }
            }

            HStack(spacing: 8) {
                Button(s.paused ? t("恢复守护", "Resume") : t("暂停守护", "Pause")) {
                    vm.togglePause(currentlyPaused: s.paused)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isBusy)

                Button(t("立即熄屏", "Display Off")) {
                    vm.runUserDisplayAction("off", label: t("熄屏", "Display Off"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isBusy)

                Button(t("唤醒屏幕", "Wake Display")) {
                    vm.runUserDisplayAction("wake", label: t("唤醒屏幕", "Wake Display"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isBusy)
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
                Button(t("日常", "Daily")) { vm.applyPreset("daily") }.controlSize(.mini).buttonStyle(.bordered)
                Button(t("远程", "Remote")) { vm.applyPreset("remote") }.controlSize(.mini).buttonStyle(.bordered)
                Button(t("省电", "Saver")) { vm.applyPreset("saver") }.controlSize(.mini).buttonStyle(.bordered)
                Button(t("服务器", "Server")) { vm.applyPreset("server") }.controlSize(.mini).buttonStyle(.bordered)
                Spacer(minLength: 2)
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
                numericSettingRow(
                    t("深度节能阈值 (%)", "Deep Save (%)"),
                    help: t("未插电合盖且电量 ≤ 此值时，提前开启低电量模式并关闭 Power Nap；设为高于休眠阈值可先省电保活。", "When on battery with lid closed and charge <= this value, enables Low Power Mode and disables Power Nap while staying awake."),
                    value: $vm.draft.deepSaveThreshold, range: 0...100, step: 5
                )
                numericSettingRow(
                    t("低电量休眠 (%)", "Sleep Threshold (%)"),
                    help: t("未插电且电量 ≤ 此值时解除防休眠；若合盖且开启主动休眠，宽限期后会让 Mac 主动休眠以保留电量。", "When on battery and charge <= this value, releases sleep prevention and triggers active sleep if lid is closed."),
                    value: $vm.draft.sleepThreshold, range: 0...100, step: 5
                )
                numericSettingRow(
                    t("巡检间隔 (秒)", "Check Interval (s)"),
                    help: t("守护进程每隔多少秒检查一次电源、合盖、温度并纠正系统防休眠偏差（默认 5 秒）。", "How often (in seconds) the daemon checks power, lid, thermal state, and corrects SleepDisabled (default 5s)."),
                    value: $vm.draft.checkInterval, range: 1...60, step: 1
                )
                numericSettingRow(
                    t("休眠宽限期 (秒)", "Sleep Grace (s)"),
                    help: t("电量首次跌入低电量阈值后，等待多少秒再次复查确认仍满足条件再发起休眠（避免瞬时读数波动）。", "Grace delay (in seconds) before re-checking conditions and requesting sleep after hitting low battery."),
                    value: $vm.draft.sleepGraceSeconds, range: 0...600, step: 5
                )

                HStack {
                    Text(t("显示模式", "Display Mode")).font(.caption)
                    SettingHelpButton(text: t("控制是否阻止显示器熄屏：常亮=保活时保持屏幕亮；跟随系统=允许按系统设置熄屏；合盖熄屏=仅开盖保活。", "Controls display sleep: Always On keeps displays awake; System lets macOS sleep displays; Lid Off releases display on lid close."))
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

                HStack {
                    Text(t("过热保护", "Thermal Guard")).font(.caption)
                    SettingHelpButton(text: t("当系统热压力达到所选等级（如 Serious）时自动暂停防休眠，降温后恢复。", "Automatically suspends keep-awake when macOS thermal pressure reaches the selected level, resuming once cooled."))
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

                HStack {
                    Toggle(t("低电量合盖开启深度节能", "Enable Deep Save on low battery"), isOn: $vm.draft.enableDeepSave)
                        .font(.caption)
                    SettingHelpButton(text: t("在触发节能时自动切换为低电量模式并关闭 Power Nap；开盖或插电后自动还原原设置。", "Toggles Low Power Mode on and Power Nap off during Deep Save; restores original settings on lid open or AC."))
                }
                HStack {
                    Toggle(t("低电量合盖主动触发休眠", "Enable active sleep on low battery"), isOn: $vm.draft.enableActiveSleep)
                        .font(.caption)
                    SettingHelpButton(text: t("关闭后达到低电量阈值仅解除防休眠，不主动执行 pmset sleepnow。", "When off, low battery only releases SleepDisabled without actively calling pmset sleepnow."))
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            )

            HStack {
                Button(t("重置", "Reset")) { vm.draft = vm.savedConfig }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!vm.hasUnsavedChanges || vm.isBusy)
                Spacer()
                Button(t("保存并应用", "Save & Apply")) { vm.saveDraftConfig() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!vm.hasUnsavedChanges || vm.isBusy)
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
        if !vm.isDaemonRunning { return t("守护未运行", "Daemon Stopped") }
        if s.paused { return t("已暂停", "Paused") }
        switch s.decision {
        case "KEEP_AWAKE": return s.deepSaveActual ? t("深度节能保活", "Deep Save") : t("保持运行", "Keep Awake")
        case "THERMAL_THROTTLE": return t("过热保护", "Thermal Guard")
        case "LOW_BATTERY_SLEEP": return t("低电量休眠", "Low Battery")
        default: return t("允许休眠", "Allow Sleep")
        }
    }

    private func numericSettingRow(_ title: String, help: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int) -> some View {
        HStack {
            Text(title)
                .font(.caption)
            SettingHelpButton(text: help)
            Spacer()
            TextField("", value: Binding(
                get: { value.wrappedValue },
                set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }
            ), format: .number)
            .textFieldStyle(.roundedBorder)
            .font(.caption.monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: 54)
            Stepper("", value: value, in: range, step: step)
                .labelsHidden()
        }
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

    private func nextTransitionText(_ s: LidFoxExplainSnapshot) -> String {
        if !zh { return s.nextTransition }
        if s.paused { return "恢复守护后重新评估策略" }
        if s.decision == "THERMAL_THROTTLE" { return "温度回落至安全范围后恢复保活" }
        if s.powerSource == "Battery" && s.batteryPct <= s.lowBatteryThreshold {
            return "插电或电量高于 \(s.lowBatteryThreshold)% 后恢复保活"
        }
        if s.deepSaveEnabled && s.powerSource == "Battery" && s.batteryPct > s.deepSaveThreshold && s.deepSaveThreshold > s.lowBatteryThreshold {
            return "合盖且电量 ≤ \(s.deepSaveThreshold)% 时开启深度节能"
        }
        return s.activeSleepEnabled
            ? "合盖且电量 ≤ \(s.lowBatteryThreshold)% 时主动休眠"
            : "电量 ≤ \(s.lowBatteryThreshold)% 时解除防休眠（允许系统休眠）"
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
        if !vm.isDaemonRunning { return .red }
        if s.paused { return .orange }
        switch s.decision {
        case "KEEP_AWAKE": return s.deepSaveActual ? .green : .blue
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
