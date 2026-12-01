import Foundation
import Network
import SwiftUI

enum HarrieWatch {
    static func run(config: URL, state: URL, parent: pid_t) async {
        guard parent > 1, getppid() == parent else { return }
        let monitor = NWPathMonitor()
        let first = AsyncStream<Bool> { continuation in
            monitor.pathUpdateHandler = { _ in
                continuation.yield(true)
                continuation.finish()
            }
        }
        monitor.start(queue: DispatchQueue(label: "gent.corvus.harrie.network"))
        defer { monitor.cancel() }
        var updates = first.makeAsyncIterator()
        guard await updates.next() != nil else { return }
        var lastAttempt: TimeInterval?
        var offlineSince: TimeInterval?
        var lastCheck = Date()
        var lastStatus = ""
        var tailnetWasConnected = false
        var routeWasOffline = false
        var lastTailnetCheck = -Double.infinity
        while !Task.isCancelled, getppid() == parent {
            let now = ProcessInfo.processInfo.systemUptime
            let time = Date()
            if abs(time.timeIntervalSince(lastCheck)) > 12 { offlineSince = nil }
            lastCheck = time
            let path = monitor.currentPath
            if path.status == .unsatisfied {
                if offlineSince == nil { offlineSince = now }
            } else {
                offlineSince = nil
            }
            let status: String
            do {
                let settings = try Manifest(String(contentsOf: config, encoding: .utf8))
                let ssid = settings.read(String.self, "ssid") ?? ""
                guard validSSID(ssid) else { throw ConfigurationError.invalidSSID }
                if path.status == .satisfied {
                    let wifi = path.usesInterfaceType(.wifi)
                    let current = wifi ? try? await currentSSID() : nil
                    if current == ssid {
                        status = "On hotspot"
                    } else if wifi && current == nil {
                        status = "Wi-Fi online · hotspot unverified"
                    } else {
                        status = "Other connection online"
                    }
                } else if let offlineSince {
                    if now - offlineSince < 20 {
                        status = "Offline · waiting before reconnecting"
                    } else if lastAttempt.map({ now - $0 >= 30 }) ?? true {
                        lastAttempt = now
                        let device = try await wifiDevice()
                        guard getppid() == parent else { return }
                        if monitor.currentPath.status == .unsatisfied {
                            let output = try await Commands.run(["/usr/sbin/networksetup", "-setairportnetwork", device, ssid], timeout: 12)
                            guard output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                throw HubError("macOS reported a problem joining the hotspot.")
                            }
                            status = monitor.currentPath.status == .satisfied ? "Connection restored · checking hotspot" : "Join requested · waiting for a route"
                        } else {
                            status = "Network changed · checking connection"
                        }
                    } else {
                        status = "Offline · retry cooldown"
                    }
                } else {
                    status = "macOS is establishing a route"
                }
            } catch {
                status = error is ConfigurationError || (error as NSError).code == NSFileReadNoSuchFileError
                    ? "Hotspot name missing or invalid" : "Hotspot recovery unavailable · check saved network and permissions"
            }
            if path.status == .unsatisfied, tailnetWasConnected { routeWasOffline = true }
            if path.status == .satisfied, now - lastTailnetCheck > 15 {
                lastTailnetCheck = now
                let global = try? Manifest(String(contentsOf: HubPaths.root.appendingPathComponent("hub.toml"), encoding: .utf8))
                if global?.read(Bool.self, "harrie_restore_tailnet", section: "studio") == true {
                    let tailnet = await ServiceCheck.tailscale()
                    if routeWasOffline && tailnet == "Disconnected" && getppid() == parent {
                        _ = try? await Commands.run(["tailscale", "up"], timeout: 12)
                    }
                    routeWasOffline = false
                    tailnetWasConnected = tailnet == "Connected"
                } else {
                    routeWasOffline = false
                    tailnetWasConnected = false
                }
            }
            if status != lastStatus {
                try? HubPaths.write(status, to: state)
                print(status)
                fflush(stdout)
                lastStatus = status
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private enum ConfigurationError: Error { case invalidSSID }

    static func validSSID(_ ssid: String) -> Bool {
        !ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            ssid.utf8.count <= 32 && !ssid.hasPrefix("-") &&
            !ssid.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func reconnect(_ ssid:String) async throws {
        guard validSSID(ssid) else { throw HubError("Invalid hotspot name.") }
        let device=try await wifiDevice()
        let output=try await Commands.run(["/usr/sbin/networksetup","-setairportnetwork",device,ssid],timeout:12)
        guard output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw HubError("macOS reported a join error.") }
    }

    private static func wifiDevice() async throws -> String {
        let ports = try await Commands.run(["/usr/sbin/networksetup", "-listallhardwareports"], timeout: 5)
        for group in ports.components(separatedBy: "\n\n") {
            let lines = group.split(separator: "\n")
            guard lines.contains("Hardware Port: Wi-Fi") || lines.contains("Hardware Port: AirPort"),
                  let line = lines.first(where: { $0.hasPrefix("Device: ") }) else { continue }
            let device = String(line.dropFirst("Device: ".count))
            if device.range(of: #"^en[0-9]+$"#, options: .regularExpression) != nil { return device }
        }
        throw HubError("Wi-Fi interface unavailable.")
    }

    private static func currentSSID() async throws -> String? {
        let device = try await wifiDevice()
        let response = try await Commands.run(["/usr/sbin/networksetup", "-getairportnetwork", device], timeout: 5)
        let prefix = "Current Wi-Fi Network: "
        guard response.hasPrefix(prefix) else { return nil }
        return String(response.dropFirst(prefix.count)).trimmingCharacters(in: .newlines)
    }
}

struct HarrieView: View {
    @ObservedObject var hub: Hub
    @State private var message = ""

    var body: some View {
        Page("Network") {
            HarrieBrand()
            Text("Harrie 0 brings back your saved iPhone hotspot when the Mac loses its route. Enter the exact hotspot name, then start the watchdog.")
                .foregroundStyle(.secondary)
            if let module = hub.modules.first(where: { $0.id == "harrie" }) {
                LabeledContent("Wi-Fi watchdog", value: hub.harrieStatus)
                LabeledContent("Corvus Nightfall", value: hub.nightfall)
                HarrieTailnetView()
                Toggle("Restore a previously connected tailnet after Wi-Fi loss", isOn: Binding {
                    (try? Manifest(hub.themeText))?.read(Bool.self, "harrie_restore_tailnet", section: "studio") ?? false
                } set: { enabled in
                    do { try hub.updateStudio(["harrie_restore_tailnet": Manifest.literal(enabled)]); message = "" }
                    catch { message = error.localizedDescription }
                })
                if !message.isEmpty { Text(message).foregroundStyle(.red) }
                SchemaView(hub: hub, module: module)
                HStack {
                    Button("Start Wi-Fi watchdog") { hub.act("start", module: module) }
                        .buttonStyle(.borderedProminent)
                        .disabled(hub.states[module.id] == "Running" || hub.busy.contains(module.id))
                    Button("Stop Wi-Fi watchdog") { hub.act("stop", module: module) }
                        .disabled(hub.states[module.id] != "Running" || hub.busy.contains(module.id))
                }
                if let log = hub.logs[module.id] {
                    Text(log).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
    }
}
