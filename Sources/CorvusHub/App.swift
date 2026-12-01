import AppKit
import Carbon
import Charts
import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

@main
enum CorvusEntry {
    @MainActor static func main() async {
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first?.hasPrefix("--demo-") == true {
            exit(await Demos.run(Array(arguments.dropFirst())))
        }
        if arguments.dropFirst().first == "--harrie-watch" {
            guard arguments.count == 5, let parent = pid_t(arguments[4]) else { return }
            await HarrieWatch.run(config: URL(fileURLWithPath: arguments[2]),
                                  state: URL(fileURLWithPath: arguments[3]), parent: parent)
        } else {
            CorvusHubApp.main()
        }
    }
}

struct CorvusHubApp: App {
    @NSApplicationDelegateAdaptor(HubDelegate.self) private var delegate

    var body: some Scene {
        Window("Corvus Hub", id: "hub") {
            HubWindow(hub: delegate.hub)
                .frame(minWidth: 850, minHeight: 580)
        }
        .defaultSize(width: 1050, height: 700)
        .commands {
            CommandMenu("Corvus") {
                Button("Corvus Studio") { delegate.hub.requestPage(.studio) }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Button("Virtual machines") { delegate.hub.requestPage(.machines) }
                    .keyboardShortcut("m", modifiers: [.command, .option])
            }
            #if canImport(Sparkle)
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { delegate.updater?.checkForUpdates(nil) }
                    .disabled(delegate.updater == nil)
            }
            #endif
        }

    }
}

@MainActor
final class HubDelegate: NSObject, NSApplicationDelegate {
    let hub = Hub()
    #if canImport(Sparkle)
    private(set) var updater: SPUStandardUpdaterController?
    #endif
    private var ready=false
    private var pendingURLs:[URL]=[]
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.count==3, CommandLine.arguments[1]=="--menu-screenshots" {
            let directory=URL(fileURLWithPath:CommandLine.arguments[2])
            hub.bootstrap()
            hub.menuBar.start()
            Task {
                try? await Task.sleep(for:.seconds(3))
                do { try await hub.menuBar.exportPreviews(to:directory); await hub.shutdown(); exit(0) }
                catch { FileHandle.standardError.write(Data(error.localizedDescription.utf8)); exit(1) }
            }
            return
        }
        #if canImport(Sparkle)
        if Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
        #endif
        hub.bootstrap()
        hub.applyStudioAppearance()
        hub.menuBar.start()
    }
    func application(_ application:NSApplication, open urls:[URL]) {
        for url in urls where url.scheme=="corvus-hub" {
            if url.host=="battleship" { hub.hud.show() }
            if url.host=="folder" {
                let id=url.lastPathComponent
                if Module.validID(id),hub.shelf.folders.contains(where:{$0.id==id}) { hub.shelf.open("folder:"+id) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        if !flag { hub.requestPage(.workspace) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await hub.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@MainActor
final class HUDController {
    private weak var hub: Hub?
    private var panel: NSPanel?
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(hub: Hub) { self.hub = hub }

    func configureHotKey(enabled: Bool) {
        if let key { UnregisterEventHotKey(key); self.key = nil }
        guard enabled else { return }
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard result == noErr, identifier.signature == 0x43485653, identifier.id == 1 else { return OSStatus(eventNotHandledErr) }
                let controller = Unmanaged<HUDController>.fromOpaque(context).takeUnretainedValue()
                Task { @MainActor in controller.toggle() }
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey | cmdKey),
                                         EventHotKeyID(signature: 0x43485653, id: 1), GetApplicationEventTarget(), 0, &key)
        if status != noErr { hub?.notices["Settings"] = "Could not register Control–Option–Command–H (\(status))." }
    }

    func show() {
        guard let hub else { return }
        if panel == nil {
            let hud = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            hud.title = "Battleship"
            hud.level = .floating
            hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            hud.hidesOnDeactivate = false
            hud.isOpaque = false
            hud.backgroundColor = .clear
            hud.contentView = NSHostingView(rootView:
                HUDDetails(hub:hub).padding(18).font(.custom(hub.theme.font,size:12))
                    .foregroundStyle(Color(hubHex:hub.theme.green,fallback:.green)).background(.black)
            )
            panel = hud
        }
        hub.hudVisible = true
        place()
        panel?.orderFrontRegardless()
    }

    func toggle() {
        guard let hub else { return }
        if hub.hudVisible { panel?.orderOut(nil); hub.hudVisible = false }
        else { show() }
    }

    func place() {
        guard let panel,let screen=NSScreen.main else { return }
        let frame=screen.visibleFrame
        let width=min(700,frame.width)
        let height=min(455,frame.height)
        panel.setFrame(NSRect(x:frame.midX-width/2,y:frame.maxY-height-12,width:width,height:height),display:true)
    }

}

extension Color {
    init(hubHex: String, fallback: Color) {
        let hex = hubHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if hex.count == 6, let rgb = UInt32(hex, radix: 16) {
            self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        } else { self = fallback }
    }
}

struct HUDDetails: View {
    @ObservedObject var hub: Hub
    var green: Color { Color(hubHex: hub.theme.green, fallback: .green) }
    var amber: Color { Color(hubHex: hub.theme.amber, fallback: .orange) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Battleship HUD").font(.title2.bold())
                    Spacer()
                    Text(hub.network)
                    Text("Nightfall · \(hub.nightfall)").foregroundStyle(hub.nightfall == "Online" ? green : amber)
                }
                CreditStrip(brain:hub.brain)
                Text("Harrie 0 · Wi-Fi · " + hub.harrieStatus).foregroundStyle(amber)
                HStack(spacing: 12) {
                    metric("CPU", \.cpu)
                    metric("RAM", \.ram)
                    metric("Disk", \.disk)
                }
                if let latest = hub.samples.last {
                    Text(ByteCountFormatter.string(fromByteCount: latest.free, countStyle: .file) + " free on the home volume")
                        .foregroundStyle(latest.disk >= 0.9 ? amber : green)
                }
                Divider()
                BackgroundServices()
                ProcessPanel()
                Divider()
                ForEach(agentNames, id: \.self) { name in
                    let report = hub.agents.first { $0.id == name.lowercased() }
                    HStack(alignment: .top, spacing: 12) {
                        Text(name).bold().frame(width: 95, alignment: .leading)
                        VStack(alignment: .leading) {
                            Text(report?.task ?? "No report").lineLimit(2)
                            if let progress = report?.progress { ProgressView(value: progress, total: 100).tint(green) }
                        }
                        Spacer()
                        if let eta = report?.eta { Text(eta).foregroundStyle(amber) }
                        Text(report?.creditsLeft.map { "\($0.formatted()) left" } ?? "Usage —")
                        if let report, Date().timeIntervalSince(report.updated) > 180 { Text("Stale").foregroundStyle(amber) }
                    }
                }
                Divider()
                ForEach(hub.modules) { module in
                    HStack {
                        Health(state: hub.states[module.id])
                        Text(module.name)
                        Spacer()
                        Text(hub.states[module.id] ?? "Idle")
                    }
                }
            }
            .padding(3)
        }
    }

    private var agentNames: [String] {
        let defaults = ["Codex", "Claude", "Grok", "Free models"]
        let known = Set(defaults.map { $0.lowercased() })
        return defaults + hub.agents.filter { !known.contains($0.id) }.map(\.agent)
    }

    private func metric(_ name: String, _ path: KeyPath<Metric, Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).bold()
                Spacer()
                if let last = hub.samples.last { Text(last[keyPath: path], format: .percent.precision(.fractionLength(0))) }
            }
            Chart(hub.samples) { sample in
                AreaMark(x: .value("Time", sample.id), y: .value(name, sample[keyPath: path]))
                    .foregroundStyle(green.opacity(0.15))
                LineMark(x: .value("Time", sample.id), y: .value(name, sample[keyPath: path]))
                    .foregroundStyle(name == "Disk" && sample.disk >= 0.9 ? amber : green)
            }
            .chartYScale(domain: 0...1)
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height: 32)
        }
        .padding(8)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct Health: View {
    let state: String?
    var body: some View {
        Circle().fill(["Running", "Status OK"].contains(state) ? Color.green : (["Failed", "Crashed"].contains(state) ? Color.red : Color.gray))
            .frame(width: 8, height: 8).accessibilityLabel(state ?? "Idle")
    }
}
