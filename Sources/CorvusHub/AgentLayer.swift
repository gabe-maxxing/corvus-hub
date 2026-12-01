import Foundation
import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct AgentLayer {
    static let directory = HubPaths.modules.appendingPathComponent("corvus-agents")
    static let state = directory.appendingPathComponent("state").path
    static let origin = URL(string: "http://127.0.0.1:41278")!

    struct Seat: Identifiable {
        let id: String
        let name: String
        let subscription: String
        let driver: String
        let instance: String
        let model: String
        let profile: String?
        var persona = ""
        var figure = ""
        var plugins: [String] = []

        func dressedPrompt(_ prompt: String) -> String {
            guard !persona.isEmpty || !figure.isEmpty else { return prompt }
            return "Writing style: " + persona + "\nHistorical inspiration: " + figure +
                "\nUse this for tone only. Then complete the following task.\n\n" + prompt
        }
    }

    let enabled: Bool
    let seats: [Seat]
    let project: String?
    let hasDuplicateInstances: Bool
    private let config: Manifest?

    init(_ config: Manifest?) {
        self.config = config
        enabled = config?.read(Bool.self, "enabled", section: "agent_layer") == true
        project = config?.read(String.self, "project", section: "agent_layer")
        seats = (config?.sections.keys.sorted() ?? []).compactMap { section in
            guard section.hasPrefix("agent_seats.") else { return nil }
            let id = String(section.dropFirst("agent_seats.".count))
            guard Module.validID(id),
                  let driver = config?.read(String.self, "driver", section: section),
                  let instance = config?.read(String.self, "instance", section: section), !instance.isEmpty,
                  let model = config?.read(String.self, "model", section: section), !model.isEmpty else { return nil }
            return Seat(id: id,
                        name: config?.read(String.self, "name", section: section) ?? id,
                        subscription: config?.read(String.self, "subscription", section: section) ?? "",
                        driver: driver, instance: instance, model: model,
                        profile: config?.read(String.self, "profile", section: section),
                        persona: config?.read(String.self, "persona", section: section) ?? "",
                        figure: config?.read(String.self, "historical_figure", section: section) ?? "",
                        plugins: config?.read([String].self, "plugins", section: section) ?? [])
        }
        hasDuplicateInstances = Set(seats.map(\.instance)).count != seats.count
    }

    func seat(for agent: String) throws -> Seat {
        guard !hasDuplicateInstances else { throw HubError("Use a unique T3 provider instance ID for each seat.") }
        let id = config?.read(String.self, agent, section: "agent_layer") ?? agent
        guard let seat = seats.first(where: { $0.id == id }) else {
            throw HubError("Select a Corvus Agents seat for \(agent) in hub.toml.")
        }
        return seat
    }

    struct Launch: Decodable {
        let threadId: String
        let runId: String?
    }

    struct History: Decodable {
        struct ThreadState: Decodable {
            let status: String
            let pendingRequestCount: Int
        }
        struct Message: Decodable {
            let role: String
            let runId: String?
            let text: String
        }
        let thread: ThreadState
        let messages: [Message]
    }

    private static func command(_ arguments: [String], input: String? = nil, control: AgentControl? = nil) async throws -> String {
        try await Commands.run(["t3"] + arguments + ["--base-dir", state, "--json"],
                               timeout: 25, input: input, byteLimit: 2_000_000, control: control)
    }

    func launch(seat: Seat, prompt: String, control: AgentControl) async throws -> Launch {
        guard let project, !project.isEmpty else { throw HubError("Register a T3 project and set agent_layer.project.") }
        guard !project.hasPrefix("-"), !seat.instance.hasPrefix("-"), !seat.model.hasPrefix("-") else {
            throw HubError("Invalid Corvus Agents project, instance or model.")
        }
        let json = try await Self.command(["thread", "start", project, "-", "--provider", seat.instance,
                                            "--model", seat.model], input: seat.dressedPrompt(prompt), control: control)
        return try JSONDecoder().decode(Launch.self, from: Data(json.utf8))
    }

    func history(_ thread: String, control: AgentControl? = nil) async throws -> History {
        guard !thread.isEmpty, !thread.hasPrefix("-") else { throw HubError("Invalid Corvus Agents thread.") }
        let json = try await Self.command(["thread", "show", thread, "--messages", "20"], control: control)
        return try JSONDecoder().decode(History.self, from: Data(json.utf8))
    }

    static func threadURL(node: String) -> URL? {
        guard node.hasPrefix("t3:") else { return nil }
        let thread = String(node.dropFirst(3))
        guard thread.range(of: #"^[A-Za-z0-9:_-]{1,160}$"#, options: .regularExpression) != nil,
              let text = try? String(contentsOfFile: state + "/userdata/environment-id", encoding: .utf8),
              UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines)) != nil else { return nil }
        return origin.appendingPathComponent(text.trimmingCharacters(in: .whitespacesAndNewlines))
            .appendingPathComponent(thread)
    }

    static func pairingURL(phone: Bool = false) async throws -> URL {
        let scopes = phone
            ? ["--tailscale", "--scope", "orchestration:read", "--scope", "orchestration:operate"]
            : ["--scope", "providers:manage", "--scope", "settings:write", "--scope", "orchestration:read"]
        let response: String
        do {
            response = try await Commands.run(["t3", "pair", "--base-dir", state] + scopes, timeout: 20)
        } catch {
            throw HubError(phone ? "Start Corvus Agents and connect Tailscale before pairing your phone."
                                : "Start Corvus Agents before pairing the local browser.")
        }
        let prefix = "Pairing URL: "
        guard let line = response.components(separatedBy: .newlines).first(where: { $0.hasPrefix(prefix) }),
              let url = URL(string: String(line.dropFirst(prefix.count))),
              url.user == nil, url.password == nil else { throw HubError("T3 did not return a pairing URL.") }
        if phone {
            guard url.scheme == "https", url.host?.hasSuffix(".ts.net") == true else {
                throw HubError("T3 did not return a Tailscale HTTPS pairing URL.")
            }
        } else {
            guard url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port else {
                throw HubError("T3 did not return a loopback pairing URL.")
            }
        }
        return url
    }

    private static let loginEnvironment = ["OPENAI_API_KEY", "CODEX_API_KEY", "ANTHROPIC_API_KEY",
                                           "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
                                           "CODEX_HOME", "CLAUDE_CONFIG_DIR"]

    private func providerCommand(for seat: Seat) -> [String]? {
        let variable: String
        let arguments: [String]
        switch seat.driver {
        case "codex": variable = "CODEX_HOME"; arguments = ["codex", "login"]
        case "claude": variable = "CLAUDE_CONFIG_DIR"; arguments = ["claude", "auth"]
        default: return nil
        }
        var command = ["/usr/bin/env"] + Self.loginEnvironment.flatMap { ["-u", $0] }
        if let profile = seat.profile, !profile.isEmpty {
            command.append(variable + "=" + HubPaths.expand(profile, relativeTo: HubPaths.root).path)
        }
        return command + arguments
    }

    func loginScript(for seat: Seat) throws -> URL? {
        guard let command = providerCommand(for: seat) else { return nil }
        let arguments = seat.driver == "claude" ? ["login"] : []
        let invoke = (command + arguments).map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("corvus-login-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let script = directory.appendingPathComponent("Provider Login.command")
        try HubPaths.write("#!/bin/sh\nexport PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"\nexec " + invoke + "\n", to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    func authStatus(for seat: Seat) async -> String {
        guard let prefix = providerCommand(for: seat) else { return "Check in T3" }
        let command = prefix + (seat.driver == "claude" ? ["status", "--json"] : ["status"])
        do {
            let response = try await Commands.run(command, timeout: 8)
            if seat.driver == "claude" {
                struct Status: Decodable { let loggedIn: Bool }
                let status = try JSONDecoder().decode(Status.self, from: Data(response.utf8))
                return status.loggedIn ? "Logged in" : "Login required"
            }
            return response.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("logged in")
                ? "Logged in" : "Check in T3"
        } catch { return "Login required or CLI unavailable" }
    }
}

struct AgentAccountsView: View {
    @ObservedObject var hub: Hub
    @ObservedObject var brain: BrainModel
    @Environment(\.openURL) private var openURL
    @State private var states: [String: String] = [:]
    @State private var checking = false
    @State private var pairing = false
    @State private var loginError: String?
    @State private var phoneCode: NSImage?
    @State private var showingPhoneCode = false
    @State private var setup: AgentLayer.Seat?

    var body: some View {
        List {
            Section("Corvus Agents") {
                Text(brain.agentLayer.enabled ? "Orchestrator route enabled" : "Orchestrator route disabled")
                HStack {
                    Button("Open T3") { openURL(AgentLayer.origin) }
                    Button("Pair browser") { Task { await openSignIn() } }.disabled(pairing)
                    Button("Pair phone via Tailscale") { Task { await pairPhone() } }.disabled(pairing)
                }
                if brain.agentLayer.hasDuplicateInstances {
                    Text("Assign a unique T3 provider instance ID to each seat.").foregroundStyle(.red)
                }
                if let loginError { Text(loginError).foregroundStyle(.red) }
                Button("Refresh sign-in status") { Task { await refresh() } }.disabled(checking)
            }
            Section("Seats") {
                Button("Add agent…") {
                    setup = AgentLayer.Seat(id: "", name: "", subscription: "", driver: "codex", instance: "", model: "", profile: nil)
                }
                ForEach(brain.agentLayer.seats) { seat in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(seat.name).font(.headline)
                            Spacer()
                            Button("Set up / connect") { setup = seat }
                                .buttonStyle(.borderless).disabled(pairing)
                        }
                        Text([seat.subscription, seat.driver, states[seat.id] ?? "Sign-in unchecked"]
                            .filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
                        if !seat.figure.isEmpty { Text("Inspired by " + seat.figure).font(.caption) }
                        if !seat.plugins.isEmpty { Text(seat.plugins.joined(separator: ", ")).font(.caption) }
                        if let credits = brain.credits.first(where: { $0.id == seat.id }) {
                            if let remaining = credits.remaining {
                                ProgressView(value: remaining) {
                                    Text(remaining.formatted(.percent) + " estimated remaining")
                                }
                            } else {
                                Text("\(credits.tokens) estimated tokens today").font(.caption)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Accounts")
        .sheet(item: $setup) { seat in
            AgentSetupForm(hub: hub, seat: seat) { refreshed in
                setup = nil
                Task { await openSignIn(refreshed) }
            }
        }
        .sheet(isPresented: $showingPhoneCode, onDismiss: { phoneCode = nil }) {
            VStack(spacing: 16) {
                Text("Pair your phone with Corvus Agents").font(.headline)
                if let phoneCode {
                    Image(nsImage: phoneCode).interpolation(.none).resizable()
                        .scaledToFit().frame(width: 240, height: 240).padding(10).background(.white)
                        .accessibilityLabel("One-time T3 mobile pairing QR code")
                }
                Text("Scan with T3 on your Tailscale-connected phone. The code expires in five minutes.")
                Button("Done") { showingPhoneCode = false }
            }.padding(24)
        }
        .task(id: brain.agentLayer.seats.map(\.id)) { await refresh() }
    }

    private func openSignIn(_ seat: AgentLayer.Seat? = nil) async {
        pairing = true
        loginError = nil
        defer { pairing = false }
        do {
            if let seat, let script = try brain.agentLayer.loginScript(for: seat) {
                guard NSWorkspace.shared.open(script) else { throw HubError("Could not open the provider login in Terminal.") }
            } else {
                openURL(try await AgentLayer.pairingURL())
            }
        }
        catch { loginError = error.localizedDescription }
    }

    private func pairPhone() async {
        pairing = true
        loginError = nil
        defer { pairing = false }
        do {
            let url = try await AgentLayer.pairingURL(phone: true)
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(url.absoluteString.utf8)
            guard let output = filter.outputImage,
                  let pixels = CIContext().createCGImage(output, from: output.extent) else {
                throw HubError("Could not render the pairing QR code.")
            }
            phoneCode = NSImage(cgImage: pixels, size: output.extent.size)
            showingPhoneCode = true
        } catch { loginError = error.localizedDescription }
    }

    private func refresh() async {
        checking = true
        defer { checking = false }
        let layer = brain.agentLayer
        for seat in layer.seats {
            guard !Task.isCancelled else { return }
            states[seat.id] = await layer.authStatus(for: seat)
        }
    }
}

struct AgentSetupForm: View {
    @ObservedObject var hub: Hub
    @Environment(\.dismiss) private var dismiss
    let originalID: String
    let connect: (AgentLayer.Seat) -> Void
    @State private var id: String
    @State private var name: String
    @State private var driver: String
    @State private var instance: String
    @State private var model: String
    @State private var profile: String
    @State private var persona: String
    @State private var figure: String
    @State private var plugins: String
    @State private var message = ""

    init(hub: Hub, seat: AgentLayer.Seat, connect: @escaping (AgentLayer.Seat) -> Void) {
        self.hub = hub
        self.originalID = seat.id
        self.connect = connect
        _id = State(initialValue: seat.id)
        _name = State(initialValue: seat.name)
        _driver = State(initialValue: seat.driver)
        _instance = State(initialValue: seat.instance)
        _model = State(initialValue: seat.model)
        _profile = State(initialValue: seat.profile ?? "")
        _persona = State(initialValue: seat.persona)
        _figure = State(initialValue: seat.figure)
        _plugins = State(initialValue: seat.plugins.joined(separator: ", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect agent").font(.title2.bold())
            Form {
                TextField("Seat ID", text: $id).disabled(!originalID.isEmpty)
                TextField("Display name", text: $name)
                TextField("Driver (codex, claude, cursor…)", text: $driver)
                TextField("Provider instance ID in T3", text: $instance)
                TextField("Model slug", text: $model)
                TextField("CLI profile folder (optional)", text: $profile)
                TextField("Personality", text: $persona)
                TextField("One historical figure", text: $figure)
                TextField("Existing plugins (comma-separated)", text: $plugins)
            }
            Text("Plugin names describe your setup. Manage permissions and installation in the provider.")
                .foregroundStyle(.secondary)
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save only") { save(openLogin: false) }
                Button("Save and log in") { save(openLogin: true) }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 520)
    }

    private func save(openLogin: Bool) {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let instance = instance.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let driver = driver.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Module.validID(id), Module.validID(driver), !instance.isEmpty, !model.isEmpty,
              !instance.hasPrefix("-"), !model.hasPrefix("-"), persona.count <= 400, figure.count <= 100,
              plugins.count <= 500, !hub.brain.agentLayer.seats.contains(where: {
                  (originalID.isEmpty && $0.id == id) || ($0.id != id && $0.instance == instance)
              }) else {
            message = "Use a unique seat ID and provider instance, and fill in the driver and model."
            return
        }
        let fields = ["name": name.isEmpty ? id : name, "driver": driver, "instance": instance, "model": model,
                      "profile": profile, "persona": persona, "historical_figure": figure]
        var values = fields.mapValues(Manifest.literal)
        values["plugins"] = Manifest.literal(plugins.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        do {
            try hub.updateConfigSection("agent_seats." + id, values: values)
            if openLogin, let saved = hub.brain.agentLayer.seats.first(where: { $0.id == id }) {
                connect(saved)
            } else { dismiss() }
        } catch { message = error.localizedDescription }
    }
}
