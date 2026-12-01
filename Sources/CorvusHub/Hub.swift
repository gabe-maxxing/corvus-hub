import Foundation
import Darwin
import SwiftUI

enum Commands {
    static func process(_ args: [String], in folder: URL) throws -> Process {
        guard let executable = args.first, !executable.isEmpty else { throw HubError("Command is empty.") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = args
        process.currentDirectoryURL = folder
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = [
            HubPaths.home.appendingPathComponent("bin").path,
            HubPaths.home.appendingPathComponent(".local/bin").path,
            HubPaths.home.appendingPathComponent(".local/share/corvus-homebrew/bin").path,
            "/opt/homebrew/bin", "/usr/local/bin", environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        ].joined(separator: ":")
        environment["NOTIFY"] = "off"
        environment.removeValue(forKey:"CORVUS_BUS_TOKEN")
        if executable == "codex" || executable == "claude" {
            for key in ["ANTHROPIC_ADMIN_KEY","OPENAI_ADMIN_KEY","GH_TOKEN","GITHUB_TOKEN","XAI_API_KEY","DEEPSEEK_API_KEY","OPENROUTER_API_KEY"] {
                environment.removeValue(forKey:key)
            }
        }
        if URL(fileURLWithPath: executable).lastPathComponent == "t3" {
            for key in ["CORVUS_BUS_TOKEN", "GITHUB_TOKEN", "GH_TOKEN", "OPENAI_API_KEY", "OPENAI_ADMIN_KEY",
                        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_ADMIN_KEY", "CLAUDE_CODE_OAUTH_TOKEN",
                        "CODEX_API_KEY", "XAI_API_KEY", "OPENROUTER_API_KEY", "DEEPSEEK_API_KEY", "CURSOR_API_KEY",
                        "T3CODE_LAN", "T3CODE_TAILSCALE_SERVE", "T3CODE_DEV_AUTH_TOKEN", "T3CODE_BOOTSTRAP_FD"] {
                environment.removeValue(forKey: key)
            }
        }
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GH_PROMPT_DISABLED"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        return process
    }

    private static let registry = CommandRegistry()

    static func interruptAll() { registry.stop() }

    private static let commandQueue = DispatchQueue(label: "gent.corvus.hub.commands", attributes: .concurrent)

    // Darwin Foundation's Process launches the child as its own process-group leader.
    // Only signal a group if its ID was verified immediately after launch.
    static func signal(_ signal: Int32, process: Process, group: pid_t?) {
        if let group { kill(-group, signal) }
        else if process.isRunning { kill(process.processIdentifier, signal) }
    }

    static func group(for process: Process) -> pid_t? {
        let pid = process.processIdentifier
        return getpgid(pid) == pid ? pid : nil
    }

    static func run(_ args: [String], in folder: URL = HubPaths.home, timeout: Double = 60, input: String? = nil, byteLimit: Int = 65536, control: AgentControl? = nil) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            commandQueue.async { continuation.resume(with: Result { try runSync(args, in: folder, timeout: timeout, input: input, byteLimit: byteLimit, control:control) }) }
        }
    }

    private static func runSync(_ args: [String], in folder: URL, timeout: Double, input: String?, byteLimit: Int, control: AgentControl?) throws -> String {
        let control=control ?? AgentControl()
        let job=UUID()
        guard registry.add(job,control) else { throw HubError("Hub is quitting.") }
        defer { registry.remove(job) }
        let process = try process(args, in: folder)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        var inputFile: FileHandle?
        if let input {
            var template = Array((NSTemporaryDirectory() + "corvus-input.XXXXXX").utf8CString)
            let fd = mkstemp(&template)
            guard fd >= 0 else { throw HubError("Could not stage command input.") }
            unlink(template)
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try file.write(contentsOf: Data(input.utf8))
            try file.seek(toOffset: 0)
            inputFile = file
            process.standardInput = file
        }
        if control.stopped { throw HubError("Interrupted in Hub.") }
        try process.run()
        try? inputFile?.close()
        let group = group(for: process)
        control.attach(process,group:group)
        defer { control.detach() }
        let descriptor = output.fileHandleForReading.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            signal(SIGKILL, process: process, group: group)
            throw HubError("Could not read command output.")
        }
        var deadline = ProcessInfo.processInfo.systemUptime + timeout
        var lastTick = ProcessInfo.processInfo.systemUptime
        var buffer = [UInt8](repeating: 0, count: 8192)
        var tail = Data()

        func drain() -> Int {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count > 0 {
                tail.append(contentsOf: buffer.prefix(count))
                if tail.count > byteLimit { tail.removeFirst(tail.count - byteLimit) }
            }
            return count
        }

        while process.isRunning {
            let now=ProcessInfo.processInfo.systemUptime
            if control.paused { deadline += now-lastTick }
            lastTick=now
            if now >= deadline {
                signal(SIGKILL, process: process, group: group)
                process.waitUntilExit()
                throw HubError("Command timed out after \(Int(timeout)) seconds.")
            }
            if drain() <= 0 { Thread.sleep(forTimeInterval: 0.02) }
        }
        process.waitUntilExit()
        if control.stopped { throw HubError("Interrupted in Hub.") }
        // Drain output already in the pipe without waiting for any background descendants.
        for _ in 0..<32 { if drain() <= 0 { break } }
        let message = String(decoding: tail, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw HubError(message.isEmpty ? "Command exited with status \(process.terminationStatus)." : message)
        }
        return message
    }

}

@MainActor
final class Hub: ObservableObject {
    let brain = BrainModel()
    lazy var shelf = CollectionShelf(self)
    @Published var requestModule: String?
    private var bundleOwners: [String:Set<String>] = [:]
    private var bundleLaunched = Set<String>()
    private var bundleModules: [String:Module] = [:]
    lazy var menuBar = MenuBarController(hub:self)
    @Published var agentSeats:[AgentSeat] = []
    @Published var requestedPage:HubPage?
    var revealWindow: (() -> Void)?
    let personal = PersonalSync()
    @Published var modules: [Module] = []
    @Published var states: [String: String] = [:]
    @Published var logs: [String: String] = [:]
    @Published var busy: Set<String> = []
    @Published var issues: [String] = []
    @Published var notices: [String: String] = [:]
    @Published var theme = Theme(try! Manifest())
    @Published var themeText = ""
    @Published var moduleDrafts: [String: String] = [:]
    private var moduleOriginals: [String: String] = [:]
    @Published var agents: [Report] = []
    @Published var samples: [Metric] = []
    @Published var nightfall = "Checking"
    @Published var harrieStatus = "Stopped"
    @Published var network = "Checking"
    @Published var hudVisible = false
    @Published var endpoint = "Starting"
    var configURL: URL { HubPaths.root.appendingPathComponent("hub.toml") }

    private struct Job {
        let process: Process
        let group: pid_t?
    }

    private var processes: [String: Job] = [:]
    private var stopped: Set<String> = []
    private var reports: [String: Report] = [:]
    private var server: StatusServer?
    private var metricsTask: Task<Void, Never>?
    private var pathMonitor: NetworkMonitor?
    private var lastWhitneyWindow: Bool?
    lazy var hud = HUDController(hub: self)

    func bootstrap() {
        do {
            try FileManager.default.createDirectory(at: HubPaths.status, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: configURL.path) {
                try HubPaths.write(Self.defaultConfig, to: configURL)
            }
            try loadTheme()
        } catch { notices["Settings"] = error.localizedDescription }
        do {
            for (id, source) in Self.builtins {
                let file = HubPaths.modules.appendingPathComponent(id).appendingPathComponent("module.toml")
                if !FileManager.default.fileExists(atPath: file.path) { try HubPaths.write(source, to: file) }
            }
        } catch { notices["Settings"] = error.localizedDescription }
        reload()
        brain.open()
        shelf.load(themeText)
        personal.bind(brain)
        brain.configure(themeText)
        hud.configureHotKey(enabled: theme.hotkey)
        if server == nil {
            server = StatusServer(onReport: { [weak self] report in
                Task { @MainActor in self?.receive(report) }
            }, onState: { [weak self] state in
                Task { @MainActor in self?.endpoint = state }
            }, brain: brain.store, tailnet: (try? Manifest(themeText))?.read(String.self,"tailscale_ip",section:"bus"),
               tailnetAgents: (try? Manifest(themeText))?.read([String].self,"tailscale_agents",section:"bus") ?? [])
            server?.start()
        }
        if pathMonitor == nil {
            pathMonitor = NetworkMonitor { [weak self] label in
                Task { @MainActor in self?.network = label }
            }
        }
        if metricsTask == nil {
            metricsTask = Task { [weak self] in
                var previous = CPUCounters.read()
                var ticks = 0
                while !Task.isCancelled, let self {
                    let current = CPUCounters.read()
                    samples.append(Metric.read(cpu:current.usage(since:previous)))
                    if samples.count > 60 { samples.removeFirst() }
                    previous = current
                    refreshReports()
                    brain.tick()
                    agentSeats=AgentSeat.read(brain:brain,reports:agents)
                    refreshHarrie()
                    if ticks % 10 == 0 { probeNightfall(); scheduleWhitney() }
                    ticks += 1
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }

    private func refreshHarrie() {
        let state = states["harrie"] ?? "Stopped"
        guard state == "Running", let module = modules.first(where: { $0.id == "harrie" }) else {
            if harrieStatus != state { harrieStatus = state }
            return
        }
        let status = (try? String(contentsOf: module.folder.appendingPathComponent("watch.status"), encoding: .utf8)) ?? "Checking"
        if harrieStatus != status { harrieStatus = status }
    }

    private func probeNightfall() {
        let host = theme.nightfall
        guard host.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
            nightfall = "Invalid host"
            return
        }
        Task {
            let result = try? await Commands.run(["ssh", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=3", host, "true"], timeout: 5)
            if theme.nightfall == host { nightfall = result == nil ? "Unreachable" : "Online" }
        }
    }

    private func receive(_ report: Report) {
        if reports[report.id] == nil, reports.count >= 256,
           let oldest = reports.min(by: { $0.value.updated < $1.value.updated })?.key {
            reports.removeValue(forKey: oldest)
        }
        reports[report.id] = report
        refreshReports()
    }

    private func refreshReports() {
        let files = (try? FileManager.default.contentsOfDirectory(at: HubPaths.status, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        var combined = reports
        for file in files.prefix(256) where file.pathExtension == "json" {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, size <= StatusServer.maxBody,
                  let data = try? Data(contentsOf: file), var report = try? Report.parse(data) else { continue }
            report.updated = values.contentModificationDate ?? .distantPast
            if (combined[report.id]?.updated ?? .distantPast) <= report.updated { combined[report.id] = report }
        }
        agents = combined.values.sorted { $0.agent.localizedStandardCompare($1.agent) == .orderedAscending }
    }

    private func scheduleWhitney() {
        guard let module = modules.first(where: { $0.id == "whitney" }),
              value(module, key: "schedule_enabled") == "true" else {
            lastWhitneyWindow = nil
            return
        }
        let start = Int(value(module, key: "start_hour") ?? "9")
        let stop = Int(value(module, key: "stop_hour") ?? "18")
        guard let start, let stop, (0...23).contains(start), (0...23).contains(stop), start != stop else {
            lastWhitneyWindow = nil
            notices["Whitney"] = "Schedule requires different start and stop hours from 0 to 23."
            return
        }
        let hour = Calendar.current.component(.hour, from: Date())
        let awake = start < stop ? hour >= start && hour < stop : hour >= start || hour < stop
        guard lastWhitneyWindow != awake, !busy.contains(module.id) else { return }
        lastWhitneyWindow = awake
        whitney(awake ? "start" : "stop", module: module)
    }

    func whitney(_ action: String, module: Module) {
        if action != "status",bundleOwners[module.id]?.isEmpty == false {
            shelf.message="Whitney belongs to an active bundle. Stop the bundle first."
            return
        }
        guard !busy.contains(module.id) else { return }
        busy.insert(module.id)
        Task {
            defer { busy.remove(module.id) }
            do {
                if action == "restart" { _ = try await Commands.run(module.command("stop"), timeout: 12) }
                let command = module.command(action == "restart" ? "start" : action)
                let output = try await Commands.run(command, timeout: 12)
                if action == "start" || action == "restart" { states[module.id] = "Running" }
                else if action == "stop" { states[module.id] = "Stopped" }
                else { states[module.id] = "Status OK" }
                notices["Whitney"] = output.trimmingCharacters(in: .whitespacesAndNewlines)
                append(output, to: module.id)
            } catch {
                states[module.id] = "Failed"
                notices["Whitney"] = error.localizedDescription
                append(error.localizedDescription + "\n", to: module.id)
            }
        }
    }

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: HubPaths.modules, includingPropertiesForKeys: nil)) ?? []
        var loaded: [Module] = []
        var problems: [String] = []
        for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let id = folder.lastPathComponent
            guard Module.validID(id),id != "stats" else { continue }
            let file = folder.appendingPathComponent("module.toml")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            do { loaded.append(Module(id: id, folder: folder, manifest: try Manifest(String(contentsOf: file, encoding: .utf8)))) }
            catch { problems.append("\(id): \(error.localizedDescription)") }
        }
        modules = loaded
        issues = problems
    }

    func loadTheme() throws {
        let text = try String(contentsOf: configURL, encoding: .utf8)
        themeText = text
        let parsed=try Manifest(text)
        try Collections.validate(Collections.folders(parsed))
        try validateBundleEdits(parsed)
        theme = Theme(parsed)
        shelf.load(text)
    }

    func saveTheme() throws {
        guard !themeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw HubError("Settings are empty.") }
        let parsed = try Manifest(themeText)
        try Collections.validate(Collections.folders(parsed))
        try validateBundleEdits(parsed)
        try HubPaths.write(themeText, to: configURL)
        theme = Theme(parsed)
        shelf.load(themeText)
        brain.configure(themeText)
        hud.configureHotKey(enabled: theme.hotkey)
        hud.place()
        menuBar.configure()
    }

    func requestPage(_ page:HubPage) {
        requestedPage=page
        if let revealWindow { revealWindow() }
        else { NSApp.windows.first { $0.identifier?.rawValue == "hub" }?.makeKeyAndOrderFront(nil) }
        NSApp.activate(ignoringOtherApps:true)
    }

    func updateStudio(_ values: [String: String]) throws {
        try updateConfigSection("studio", values: values)
        applyStudioAppearance()
    }

    func updateConfigSection(_ section: String, values: [String: String]) throws {
        let heading = "[" + section + "]"
        let disk = try String(contentsOf: configURL, encoding: .utf8)
        guard disk == themeText else { throw HubError("Reload or save the Settings draft first.") }
        var lines = disk.components(separatedBy: "\n")
        if !lines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == heading }) {
            lines += ["", heading, ""]
        }
        let start = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == heading }! + 1
        for key in values.keys.sorted() {
            let end = lines[start...].firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") } ?? lines.count
            let replacement = key + " = " + values[key]!
            if let index = lines[start..<end].firstIndex(where: {
                $0.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) == key
            }) {
                lines[index] = replacement
            } else {
                lines.insert(replacement, at: end)
            }
        }
        themeText = lines.joined(separator: "\n")
        do { try saveTheme() }
        catch { themeText = disk; throw error }
    }

    func applyStudioAppearance() {
        let appearance = StudioAppearance(themeText)
        NSApp.applicationIconImage = appearance.dockIcon
    }

    func updateBarSetting<T:Encodable>(_ key:String,value:T) throws {
        let disk=try String(contentsOf:configURL,encoding:.utf8)
        guard disk==themeText else { throw HubError("Reload or save the Settings draft first.") }
        var lines=disk.components(separatedBy:"\n")
        let replacement=key+" = "+Manifest.literal(value)
        if let start=lines.firstIndex(where:{ $0.trimmingCharacters(in:.whitespaces)=="[menu_bar]" }) {
            let end=lines[(start+1)...].firstIndex { $0.trimmingCharacters(in:.whitespaces).hasPrefix("[") } ?? lines.count
            if let line=lines[(start+1)..<end].firstIndex(where:{
                $0.split(separator:"=",maxSplits:1).first?.trimmingCharacters(in:.whitespaces)==key
            }) { lines[line]=replacement } else { lines.insert(replacement,at:end) }
        } else {
            lines += ["","[menu_bar]",replacement,""]
        }
        let next=lines.joined(separator:"\n")
        _=try Manifest(next)
        try HubPaths.write(next,to:configURL)
        themeText=next
        menuBar.configure()
    }

    func prepareDraft(_ module: Module, force: Bool = false) {
        guard force || moduleDrafts[module.id] == nil else { return }
        guard let source = try? String(contentsOf: module.file, encoding: .utf8) else { return }
        moduleOriginals[module.id] = source
        moduleDrafts[module.id] = source
    }

    func hasDraft(_ module: Module) -> Bool {
        moduleDrafts[module.id] != moduleOriginals[module.id]
    }

    func saveDraft(_ module: Module) throws {
        guard let draft = moduleDrafts[module.id],
              let original = moduleOriginals[module.id],
              try String(contentsOf: module.file, encoding: .utf8) == original else {
            throw HubError("The manifest changed on disk. Reload its draft before saving.")
        }
        try save(module, source: draft)
        moduleOriginals[module.id] = draft
    }

    func save(_ module: Module, source: String) throws {
        _ = try Manifest(source)
        try HubPaths.write(source, to: module.file)
        reload()
    }

    func set(_ module: Module, key: String, literal: String) throws {
        let url = module.config ?? module.folder.appendingPathComponent("settings.toml")
        guard url.pathExtension.lowercased() == "toml" else { throw HubError("Use the dedicated editor for this config format.") }
        let existing = FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
        let config = try Manifest(existing)
        let oldValue = config.sections[""]?[key]
        var lines = existing.components(separatedBy: "\n")
        if oldValue != nil, let index = lines.firstIndex(where: { $0.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) == key }) {
            lines[index] = "\(key) = \(literal)"
        } else {
            lines.insert("\(key) = \(literal)", at: 0)
        }
        try HubPaths.write(lines.joined(separator: "\n"), to: url)
    }

    func value(_ module: Module, key: String) -> String? {
        let path = module.config ?? module.folder.appendingPathComponent("settings.toml")
        guard let source = try? String(contentsOf: path, encoding: .utf8) else { return nil }
        return (try? Manifest(source))?.sections[""]?[key]
    }

    func act(_ action: String, module: Module) {
        if ["start","stop","restart"].contains(action),bundleOwners[module.id]?.isEmpty == false {
            shelf.message="This module belongs to an active bundle. Stop the bundle first."
            return
        }
        if module.id == "whitney", ["start", "stop", "restart", "status"].contains(action) { whitney(action, module: module); return }
        guard !busy.contains(module.id) else { return }
        busy.insert(module.id)
        Task {
            defer { busy.remove(module.id) }
            do {
                switch action {
                case "start": try start(module)
                case "stop": try await stop(module)
                case "restart": try await stop(module); try start(module)
                default:
                    let args = module.command(action)
                    guard !args.isEmpty else { throw HubError("Declare the \(action) command in module.toml.") }
                    append(try await Commands.run(args, in: action == "install" ? module.folder : workingDirectory(module), timeout: action == "install" ? 600 : 30), to: module.id)
                    if action == "status", processes[module.id] == nil { states[module.id] = "Status OK" }
                }
            } catch {
                append(error.localizedDescription + "\n", to: module.id)
                if processes[module.id] == nil { states[module.id] = "Failed" }
            }
        }
    }

    func validateBundleEdits(_ config:Manifest) throws {
        if hasActiveBundle || shelf.runningBundle != nil {
            let folders=Collections.folders(config)
            guard shelf.folders.elementsEqual(folders,by:{
                $0.id==$1.id && $0.members==$1.members && $0.bundle==$1.bundle
            }) else { throw HubError("Stop active bundles before changing folder membership.") }
        }
    }

    var hasActiveBundle: Bool { bundleOwners.values.contains { !$0.isEmpty } }

    func bundleStatus(_ folder:HubFolder) -> String {
        let ids=Collections.modules(in:folder,folders:shelf.folders,modules:modules).map(\.id)
        if ids.contains(where:{ ["Failed","Crashed"].contains(states[$0]) }) { return "Failed" }
        if bundleOwners.values.contains(where:{ $0.contains(folder.id) }) {
            return ids.allSatisfy({ ["Running","Status OK"].contains(states[$0]) }) ? "Running" : "Partial"
        }
        return "Idle"
    }

    func runBundle(_ folder:HubFolder,start shouldStart:Bool) {
        guard (!shouldStart || folder.bundle),shelf.runningBundle==nil else { return }
        let current=Collections.modules(in:folder,folders:shelf.folders,modules:modules)
        let members: [Module]
        if shouldStart { members=current }
        else {
            let preferred=current.map(\.id)
            let owned=Set(bundleOwners.filter { $0.value.contains(folder.id) }.keys)
            let ids=preferred.filter { owned.contains($0) } + owned.subtracting(preferred).sorted()
            members=ids.compactMap { bundleModules[$0] }
        }
        guard !members.isEmpty,!members.contains(where:{busy.contains($0.id)}) else {
            shelf.message="This bundle is empty or a module is busy."
            return
        }
        shelf.runningBundle=folder.id
        busy.formUnion(members.map(\.id))
        Task {
            defer {
                shelf.runningBundle=nil
                busy.subtract(members.map(\.id))
            }
            var errors:[String]=[]
            let ordered=shouldStart ? members : Array(members.reversed())
            for module in ordered {
                do {
                    if shouldStart {
                        if bundleOwners[module.id]?.contains(folder.id)==true,
                           ["Running","Status OK"].contains(states[module.id]) { continue }
                        let hasOwner=bundleOwners[module.id]?.isEmpty == false
                        if processes[module.id]==nil && (!hasOwner || !["Running","Status OK"].contains(states[module.id])) {
                            if module.id=="whitney" {
                                let observation=try await Commands.run(module.command("status"),timeout:15)
                                if !observation.hasPrefix("ON") {
                                    _=try await Commands.run(module.command("start"),timeout:15)
                                    bundleLaunched.insert(module.id)
                                }
                                states[module.id]="Running"
                            } else if module.id=="windows",!module.command("status").isEmpty,
                                      (try? await Commands.run(module.command("status"),in:workingDirectory(module),timeout:5)) != nil {
                                states[module.id]="Status OK"
                            } else if !module.command("start").isEmpty {
                                try start(module)
                                bundleLaunched.insert(module.id)
                            } else {
                                _=try await Commands.run(module.command("status"),in:workingDirectory(module),timeout:15)
                                states[module.id]="Status OK"
                            }
                        }
                        bundleModules[module.id]=module
                        bundleOwners[module.id,default:[]].insert(folder.id)
                    } else if bundleOwners[module.id]?.contains(folder.id)==true {
                        let shared=(bundleOwners[module.id]?.count ?? 0)>1
                        if !shared,bundleLaunched.contains(module.id) {
                            try await stop(module)
                            bundleLaunched.remove(module.id)
                        }
                        bundleOwners[module.id]?.remove(folder.id)
                        if bundleOwners[module.id]?.isEmpty==true {
                            bundleOwners.removeValue(forKey:module.id)
                            bundleModules.removeValue(forKey:module.id)
                        }
                    }
                } catch {
                    states[module.id]="Failed"
                    errors.append(module.name+": "+error.localizedDescription)
                }
            }
            shelf.message=errors.isEmpty ? (shouldStart ? "Bundle started." : "Bundle stopped.") : errors.joined(separator:"\n")
        }
    }

    private func workingDirectory(_ module: Module) -> URL {
        FileManager.default.fileExists(atPath: module.checkout.path) ? module.checkout : module.folder
    }

    private func start(_ module: Module) throws {
        if processes[module.id] != nil { return }
        let id = module.id
        var command = module.command("start")
        if id == "harrie", command == ["@hub", "--harrie-watch"] {
            guard let executable = Bundle.main.executableURL, let config = module.config else {
                throw HubError("Harrie needs a module config file.")
            }
            let ssid = (try? Manifest(String(contentsOf: config, encoding: .utf8)))?.read(String.self, "ssid") ?? ""
            guard HarrieWatch.validSSID(ssid) else { throw HubError("Save the exact hotspot name before starting Harrie.") }
            let state = module.folder.appendingPathComponent("watch.status")
            try HubPaths.write("Checking", to: state)
            command = [executable.path, "--harrie-watch", config.path, state.path, String(getpid())]
        }
        let process = try Commands.process(command, in: workingDirectory(module))
        let pipe: Pipe?
        if id == "corvus-agents" {
            // T3's foreground banner contains a one-time pairing credential.
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            pipe = nil
        } else {
            let logs = Pipe()
            process.standardOutput = logs
            process.standardError = logs
            logs.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                Task { @MainActor in self?.append(String(decoding: data, as: UTF8.self), to: id) }
            }
            pipe = logs
        }
        process.terminationHandler = { [weak self] finished in
            Task { @MainActor in self?.finish(id, process: finished) }
        }
        do { try process.run() }
        catch { pipe?.fileHandleForReading.readabilityHandler = nil; throw error }
        processes[id] = Job(process: process, group: Commands.group(for: process))
        states[id] = "Running"
    }

    private func finish(_ id: String, process: Process) {
        guard let job = processes[id], job.process === process else { return }
        guard !stopped.contains(id) else { return }
        Commands.signal(SIGKILL, process: job.process, group: job.group)
        processes.removeValue(forKey: id)
        bundleLaunched.remove(id)
        states[id] = process.terminationStatus == 0 ? "Stopped" : "Crashed"
        append("Process exited (\(process.terminationStatus)).\n", to: id)
    }

    private func alive(_ job: Job) -> Bool {
        if job.process.isRunning { return true }
        return job.group.map { kill(-$0, 0) == 0 } ?? false
    }

    private func stop(_ module: Module) async throws {
        if let job = processes[module.id] {
            stopped.insert(module.id)
            defer { stopped.remove(module.id) }
            Commands.signal(SIGTERM, process: job.process, group: job.group)
            for _ in 0..<15 where alive(job) { try? await Task.sleep(for: .milliseconds(100)) }
            if alive(job) { Commands.signal(SIGKILL, process: job.process, group: job.group) }
            for _ in 0..<10 where alive(job) { try? await Task.sleep(for: .milliseconds(100)) }
            guard !job.process.isRunning else { throw HubError("Process did not exit.") }
            processes.removeValue(forKey: module.id)
            append("Process stopped.\n", to: module.id)
        }
        if !module.command("stop").isEmpty {
            append(try await Commands.run(module.command("stop"), in: workingDirectory(module), timeout: 15), to: module.id)
        }
        states[module.id] = "Stopped"
    }

    func shutdown() async {
        if bundleLaunched.contains("whitney"),let module=bundleModules["whitney"] {
            _=try? await Commands.run(module.command("stop"),timeout:6)
        }
        Commands.interruptAll()
        brain.interruptRunning()
        metricsTask?.cancel()
        server?.stop()
        let jobs = processes
        stopped.formUnion(jobs.keys)
        for job in jobs.values { Commands.signal(SIGTERM, process: job.process, group: job.group) }
        for _ in 0..<10 where jobs.values.contains(where: alive) { try? await Task.sleep(for: .milliseconds(100)) }
        for job in jobs.values where alive(job) { Commands.signal(SIGKILL, process: job.process, group: job.group) }
    }

    func append(_ value: String, to id: String) {
        logs[id] = String(((logs[id] ?? "") + value).suffix(24000))
    }

    nonisolated static func githubSlug(_ input: String) -> String? {
        guard let url = URLComponents(string: input), url.scheme == "https", url.host?.lowercased() == "github.com",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil else { return nil }
        var slug = String(url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        if slug.hasSuffix(".git") { slug.removeLast(4) }
        return slug.range(of: #"^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+$"#, options: .regularExpression) == nil ? nil : slug
    }

    func add(id: String, input: String, cask: Bool) async throws {
        guard Module.validID(id) else { throw HubError("Use lowercase letters, digits, underscores or hyphens for the module ID.") }
        let folder = HubPaths.modules.appendingPathComponent(id)
        guard !FileManager.default.fileExists(atPath: folder.path), !busy.contains(id) else { throw HubError("That module ID already exists.") }
        let slug = Self.githubSlug(input)
        let brew = input.range(of: #"^[A-Za-z0-9][A-Za-z0-9@+_.-]*(/[A-Za-z0-9][A-Za-z0-9@+_.-]*){0,2}$"#, options: .regularExpression) != nil
        guard slug != nil || brew else { throw HubError("Enter a Homebrew name or an HTTPS github.com/owner/repo URL.") }
        busy.insert(id)
        defer { busy.remove(id) }
        var manifest = try Manifest()
        manifest.set("name", id)
        manifest.set("version", "0.1.0")
        manifest.set("config", "settings.toml")
        manifest.set("source", slug.map { "https://github.com/" + $0 } ?? (cask ? "cask:" : "brew:") + input)
        let install = slug.map { ["git", "clone", "--", "https://github.com/" + $0, "checkout"] }
            ?? (["brew", "install"] + (cask ? ["--cask"] : []) + [input])
        manifest.set("install", install)
        for key in ["start", "stop", "status"] { manifest.set(key, [String]()) }
        manifest.set("type", "boolean", section: "settings.enabled")
        manifest.set("default", true, section: "settings.enabled")
        let module = Module(id: id, folder: folder, manifest: manifest)
        try HubPaths.write(manifest.source, to: module.file)
        reload()
        do { append(try await Commands.run(install, in: folder, timeout: 600), to: id) }
        catch {
            append(error.localizedDescription, to: id)
            states[id] = "Failed"
            throw HubError("Manifest saved. Installation failed: " + error.localizedDescription)
        }
    }

    func fork(_ module: Module) async throws {
        guard !hasDraft(module) else { throw HubError("Save or reload the module draft before forking.") }
        guard let upstream = Self.githubSlug(module.source) else { throw HubError("Fork requires a GitHub source.") }
        guard !busy.contains(module.id), processes[module.id] == nil else { throw HubError("Stop the module before switching its checkout.") }
        busy.insert(module.id)
        defer { busy.remove(module.id) }
        let login = try await Commands.run(["gh", "api", "user", "--jq", ".login"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String(upstream.split(separator: "/")[1])
        let target = "https://github.com/\(login)/\(name)"
        guard let targetSlug = Self.githubSlug(target), targetSlug.caseInsensitiveCompare(upstream) != .orderedSame else { throw HubError("The source already belongs to this GitHub account.") }
        _ = try await Commands.run(["gh", "repo", "fork", upstream, "--clone=false"])
        let parent = try await Commands.run(["gh", "api", "repos/" + targetSlug, "--jq", ".parent.full_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard parent.caseInsensitiveCompare(upstream) == .orderedSame else { throw HubError("GitHub did not confirm the expected fork.") }
        let unique = UUID().uuidString
        let staged = module.folder.appendingPathComponent("checkout-" + unique)
        let backup = module.folder.appendingPathComponent("upstream-" + unique)
        _ = try await Commands.run(["git", "clone", "--", target, staged.path], timeout: 300)
        let files = FileManager.default
        let hadCheckout = files.fileExists(atPath: module.checkout.path)
        if hadCheckout { try files.moveItem(at: module.checkout, to: backup) }
        do {
            try files.moveItem(at: staged, to: module.checkout)
            let original = try String(contentsOf: module.file, encoding: .utf8)
            guard (try Manifest(original)).sections == module.manifest.sections else {
                throw HubError("The manifest changed on disk. Reload it before switching checkouts.")
            }
            let values = [
                "source": Manifest.literal(target),
                "install": Manifest.literal(["git", "clone", "--", target, "checkout"])
            ]
            var lines = original.components(separatedBy: "\n")
            for key in values.keys.sorted() {
                let root = lines.prefix { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("[") }
                let line = "\(key) = \(values[key]!)"
                if let index = root.firstIndex(where: { $0.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) == key }) {
                    lines[index] = line
                } else { lines.insert(line, at: 0) }
            }
            try save(module, source: lines.joined(separator: "\n"))
            prepareDraft(module, force: true)
        } catch {
            if files.fileExists(atPath: module.checkout.path) { try? files.moveItem(at: module.checkout, to: staged) }
            if hadCheckout { try? files.moveItem(at: backup, to: module.checkout) }
            throw error
        }
    }

    static let defaultConfig = """
    [theme]
    font = "Menlo"
    green = "#67ff9b"
    amber = "#ffbc61"

    [hud]
    position = "top"
    click_through = true
    hotkey = true
    nightfall_host = "corvus-remote"

    [notifications]
    enabled = false
    """

    static let builtins: [String: String] = [
        "corvus-agents": """
        name = "Corvus Agents"
        version = "0.1.13"
        source = "local:t3"
        start = ["t3", "serve", "--host", "127.0.0.1", "--port", "41278", "--base-dir", "state", "--no-browser"]
        status = ["/usr/bin/curl", "--fail", "--silent", "--show-error", "--noproxy", "*", "--output", "/dev/null", "--write-out", "T3 HTTP %{http_code}", "http://127.0.0.1:41278/"]
        """,
        "keys": """
        name = "Keys"
        version = "0.1.0"
        source = "cask:karabiner-elements"
        install = ["brew", "install", "--cask", "karabiner-elements"]
        status = ["/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli", "--show-current-profile-name"]
        config = "~/.config/karabiner/karabiner.json"
        """,
        "windows": """
        name = "Windows"
        version = "0.1.0"
        source = "brew:nikitabobko/tap/aerospace"
        install = ["brew", "install", "--cask", "nikitabobko/tap/aerospace"]
        start = ["/Applications/AeroSpace.app/Contents/MacOS/AeroSpace"]
        status = ["aerospace", "list-windows", "--all"]
        config = "~/.aerospace.toml"
        """,
        "whitney": """
        name = "Whitney"
        version = "0.1.0"
        source = "local:stayawake"
        start = ["stayawake", "on"]
        stop = ["stayawake", "off"]
        status = ["stayawake", "status"]
        config = "settings.toml"

        [settings.schedule_enabled]
        type = "boolean"
        default = false

        [settings.start_hour]
        type = "integer"
        default = 9

        [settings.stop_hour]
        type = "integer"
        default = 18
        """,
        "harrie": """
        name = "Harrie"
        version = "0.1.0"
        source = "builtin:harrie"
        start = ["@hub", "--harrie-watch"]
        config = "settings.toml"

        [settings.ssid]
        label = "iPhone hotspot name"
        type = "string"
        default = ""
        """,
        "presence": """
        name = "Presence"
        version = "0.1.0"
        source = "builtin:presence"
        config = "settings.toml"

        [settings.enabled]
        type = "boolean"
        default = false
        """
    ]
}
