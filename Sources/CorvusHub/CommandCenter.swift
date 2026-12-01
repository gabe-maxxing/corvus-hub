import AppKit
import SwiftUI

enum DesktopTarget: String, CaseIterable, Identifiable {
    case duck = "DuckDuckGo", compound = "Compound", finder = "Finder", settings = "System Settings"
    var id: String { rawValue }
    var url: URL {
        switch self {
        case .duck: return URL(fileURLWithPath: "/Applications/DuckDuckGo.app")
        case .compound: return URL(fileURLWithPath: "/Applications/Compound Beta.app")
        case .finder: return FileManager.default.homeDirectoryForCurrentUser
        case .settings: return URL(fileURLWithPath: "/System/Applications/System Settings.app")
        }
    }
}

struct WorkspaceLaunchView: View {
    @ObservedObject var hub: Hub
    @State private var message = ""
    var body: some View {
        Page("Home") {
            HStack {
                ForEach(DesktopTarget.allCases) { target in
                    Button(target.rawValue) { NSWorkspace.shared.open(target.url) }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 205), spacing: 12)], alignment: .leading, spacing: 12) {
                shortcut("GitHub", "Repositories, PRs and inbox", "chevron.left.forwardslash.chevron.right", .github)
                shortcut("Notifications", "GitHub updates and source settings", "bell.slash", .notifications)
                shortcut("Notes", "Create or choose iCloud notes", "note.text", .notes)
                shortcut("Reminders", "Create or choose iCloud reminders", "checklist", .reminders)
                shortcut("Battleship", "Processes and background services", "waveform.path.ecg", .hud)
                shortcut("Focus · " + CorvusFocus.current(BarSettings(hub.themeText).mode).rawValue,
                         "Change your Hub mode", "scope", .focus)
            }
            GroupBox("Background services") {
                VStack(alignment: .leading) {
                    BackgroundServices()
                    Button("Open separate Chrome profile for agent sign-in") {
                        Task {
                            do {
                                try await launchChrome(background: false)
                                message = "Sign in within the Corvus Chrome window."
                            } catch { message = error.localizedDescription }
                        }
                    }
                    Button("Start agent Chrome in background") {
                        Task {
                            do {
                                try await launchChrome(background: true)
                                message = "Background launch requested."
                            } catch { message = error.localizedDescription }
                        }
                    }
                    Text("Connect browsing tools through their supported browser integration.")
                        .foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Harrie 0 · Wi-Fi") { hub.requestPage(.harrie) }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
        }
    }

    private func shortcut(_ title: String, _ detail: String, _ icon: String, _ page: HubPage) -> some View {
        Button {
            hub.requestPage(page)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).foregroundStyle(StudioAppearance(hub.themeText).tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .padding(9).contentShape(Rectangle())
        }.buttonStyle(.bordered)
    }

    private func launchChrome(background: Bool) async throws {
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        guard FileManager.default.fileExists(atPath: chrome.path) else { throw HubError("Google Chrome is unavailable.") }
        let profile = HubPaths.root.appendingPathComponent("browser", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = !background
        configuration.hides = background
        configuration.arguments = ["--user-data-dir=" + profile.path, "--no-default-browser-check"] +
            (background ? ["--no-startup-window"] : [])
        _ = try await NSWorkspace.shared.openApplication(at: chrome, configuration: configuration)
    }
}

enum ServiceCheck {
    static func docker() async -> String {
        do {
            let value = try await Commands.run(["docker", "--context", "desktop-linux", "info", "--format", "{{.ContainersRunning}}"], timeout: 5)
            if let count = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return "Running · \(count) containers"
            }
        } catch { }
        return "Unavailable or stopped"
    }

    static func tailscale() async -> String {
        for binary in ["tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"] {
            guard let raw = try? await Commands.run([binary, "status", "--json"], timeout: 4),
                  let data = raw.data(using: .utf8),
                  let payload = try? JSONDecoder().decode(TailnetStatus.self, from: data) else { continue }
            switch payload.BackendState {
            case "Running": return "Connected"
            case "NeedsLogin": return "Sign-in required"
            case "Stopped": return "Disconnected"
            default: return payload.BackendState
            }
        }
        return "Status unavailable"
    }

    private struct TailnetStatus: Decodable { let BackendState: String }
}

struct BackgroundServices: View {
    @State private var docker = "Checking…"
    @State private var chrome = "Checking…"
    @State private var tailnet = "Checking…"
    @State private var launching = false
    @State private var message = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Docker Desktop", value: docker)
            Button("Start Docker in background") {
                launching = true
                Task {
                    defer { launching = false }
                    do {
                        let configuration = NSWorkspace.OpenConfiguration()
                        configuration.activates = false
                        configuration.hides = true
                        let app = URL(fileURLWithPath: "/Applications/Docker.app")
                        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                        message = "Launch requested."
                        docker = await ServiceCheck.docker()
                    } catch { message = error.localizedDescription }
                }
            }.disabled(launching || docker.hasPrefix("Running"))
            LabeledContent("Chrome", value: chrome)
            LabeledContent("Tailscale", value: tailnet)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
        }
        .task {
            while !Task.isCancelled {
                async let dockerResult = ServiceCheck.docker()
                async let tailnetResult = ServiceCheck.tailscale()
                chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty ? "Stopped" : "Running"
                (docker, tailnet) = await (dockerResult, tailnetResult)
                try? await Task.sleep(for: .seconds(12))
            }
        }
    }
}

struct HarrieTailnetView: View {
    @State private var status = "Checking…"
    @State private var reconnecting = false
    var body: some View {
        VStack(alignment: .leading) {
            LabeledContent("Tailscale", value: status)
            HStack {
                Button("Reconnect Tailscale") {
                    reconnecting = true
                    Task {
                        defer { reconnecting = false }
                        status = "Connecting…"
                        do {
                            _ = try await Commands.run(["tailscale", "up"], timeout: 12)
                            status = await ServiceCheck.tailscale()
                        } catch { status = "Open Tailscale to connect or sign in" }
                    }
                }.disabled(reconnecting || status == "Connected")
                Button("Open Tailscale") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
                }
            }
        }
        .task {
            while !Task.isCancelled {
                if !reconnecting {
                    let result = await ServiceCheck.tailscale()
                    if !reconnecting { status = result }
                }
                try? await Task.sleep(for: .seconds(12))
            }
        }
    }
}

struct MacProcess: Identifiable {
    let id: Int
    let cpu: Double
    let kib: Int
    let name: String

    static func snapshot() async throws -> [Self] {
        let raw = try await Commands.run(["/bin/ps", "-axr", "-o", "pid=,pcpu=,rss=,comm="], timeout: 4,
                                         byteLimit: 2_000_000)
        return raw.split(separator: "\n").compactMap { line in
            let parts = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
            guard parts.count == 4, let pid = Int(parts[0]), let cpu = Double(parts[1]), let kib = Int(parts[2]) else { return nil }
            let name = String(parts[3]).trimmingCharacters(in: .whitespaces)
            return Self(id: pid, cpu: cpu, kib: kib, name: (name as NSString).lastPathComponent)
        }
    }
}

struct ProcessPanel: View {
    @State private var snapshot: [MacProcess] = []
    @State private var filter = ""
    @State private var memory = false
    @State private var status = "Sampling…"
    @State private var showAll = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("LIVE PROCESSES").font(.headline)
                Spacer()
                Toggle("Sort by memory", isOn: $memory).fixedSize()
                Toggle("Show all", isOn: $showAll).fixedSize()
            }
            TextField("Filter processes", text: $filter).textFieldStyle(.roundedBorder)
            Text(status.isEmpty ? "Showing \(rows.count) of \(snapshot.count) sampled" : status).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                GridRow {
                    Text("PID").foregroundStyle(.secondary)
                    Text("Process").foregroundStyle(.secondary)
                    Text("CPU").foregroundStyle(.secondary)
                    Text("RAM").foregroundStyle(.secondary)
                }
                ForEach(rows) { process in
                    GridRow {
                        Text(String(process.id)).monospacedDigit()
                        Text(process.name).lineLimit(1)
                        Text(process.cpu / 100, format: .percent.precision(.fractionLength(1))).monospacedDigit()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(process.kib) * 1024, countStyle: .memory))
                    }
                }
            }
        }.task {
            while !Task.isCancelled {
                do {
                    snapshot = try await MacProcess.snapshot()
                    status = ""
                } catch { status = "Could not refresh processes" }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private var rows: [MacProcess] {
        Array(snapshot.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
            .sorted { memory ? $0.kib > $1.kib : $0.cpu > $1.cpu }.prefix(showAll ? snapshot.count : 24))
    }
}

struct NotificationManagerView: View {
    @ObservedObject var hub: Hub
    @State private var message = ""
    @State private var ntfyStatus = ""
    @State private var checkingNtfy = false
    private let sources = ["Mail clients", "WhatsApp", "iMessage", "Instagram", "LinkedIn", "WeChat"]

    var body: some View {
        Page("Notifications") {
            GroupBox("Hub alerts") {
                VStack(alignment: .leading) {
                    LabeledContent("Outbound alerts", value: "Off")
                    LabeledContent("ntfy publishing", value: "Disabled")
                    LabeledContent("Kill switch file", value: FileManager.default.fileExists(atPath: HubPaths.root.appendingPathComponent("notify.off").path) ? "On" : "Off by default")
                    Button("Check this Mac for ntfy processes") {
                        checkingNtfy = true
                        Task {
                            defer { checkingNtfy = false }
                            do {
                                let processes = try await Commands.run(["/bin/ps", "-axww", "-o", "command="], timeout: 4, byteLimit: 2_000_000)
                                let matches = processes.split(separator: "\n").filter {
                                    $0.range(of: #"(?i)ntfy\.sh|(?:^|[/ ])ntfy\s+(?:publish|pub|serve)\b"#, options: .regularExpression) != nil
                                }.count
                                ntfyStatus = matches == 0 ? "No matching ntfy processes in this snapshot." : "\(matches) matching processes. Check their owner before stopping them."
                            } catch { ntfyStatus = "Could not check the local process list." }
                        }
                    }.disabled(checkingNtfy)
                    if !ntfyStatus.isEmpty { Text(ntfyStatus).foregroundStyle(.secondary) }
                    Button("Keep kill switch on") {
                        do {
                            try HubPaths.write("off\n", to: HubPaths.root.appendingPathComponent("notify.off"))
                            message = "Hub notification kill switch is on."
                        } catch { message = error.localizedDescription }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("GitHub") {
                VStack(alignment: .leading, spacing: 10) {
                    GitHubNotifications(compact: true)
                    Button("Open GitHub in Hub") { hub.requestPage(.github) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("Sources") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(sources, id: \.self) { source in
                        HStack {
                            Toggle(source, isOn: tracked(source)).toggleStyle(.checkbox)
                            Spacer()
                            Button("Open") { openSource(source) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Open macOS Notifications") { openSettings("Notifications") }
                Button("Open Focus settings") { openSettings("Focus") }
            }
            Text("Check a source to track it here. macOS, the source app and browser settings control delivery.")
                .foregroundStyle(.secondary)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
        }
    }

    private func tracked(_ source: String) -> Binding<Bool> {
        Binding {
            sourcesTracked.contains(source)
        } set: { value in
            var selected = sourcesTracked
            if value { selected.insert(source) } else { selected.remove(source) }
            do { try hub.updateStudio(["notification_sources": Manifest.literal(selected.sorted())]) }
            catch { message = error.localizedDescription }
        }
    }

    private var sourcesTracked: Set<String> {
        let config = try? Manifest(hub.themeText)
        return Set(config?.read([String].self, "notification_sources", section: "studio") ?? [])
    }

    private func openSource(_ source: String) {
        let path: String
        switch source {
        case "Mail clients":
            if let client = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "mailto:")!) {
                NSWorkspace.shared.open(client)
            } else {
                message = "No default mail client is available."
            }
            return
        case "WhatsApp": path = "/Applications/WhatsApp.app"
        case "iMessage": path = "/System/Applications/Messages.app"
        case "WeChat": path = "/Applications/WeChat.app"
        case "Instagram", "LinkedIn":
            let address = source == "Instagram" ? "https://www.instagram.com/" : "https://www.linkedin.com/"
            let browser = DesktopTarget.duck.url
            NSWorkspace.shared.open([URL(string: address)!], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
            return
        default: return
        }
        if !NSWorkspace.shared.open(URL(fileURLWithPath: path)) { message = source + " could not be opened." }
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.\(pane)-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
