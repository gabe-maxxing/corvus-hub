import SwiftUI

enum ConfigEdit {
    static func write(_ data: Data, original: Data?, to path: URL) throws {
        if let original {
            guard (try Data(contentsOf: path)) == original else { throw HubError("The file changed on disk. Reload it before applying.") }
            let backup = path.appendingPathExtension("hub-" + UUID().uuidString + ".bak")
            try original.write(to: backup, options: .atomic)
        } else if FileManager.default.fileExists(atPath: path.path) {
            throw HubError("The file was created on disk. Reload it before applying.")
        }
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: path, options: .atomic)
    }

    static func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

struct KeysView: View {
    private let path = HubPaths.home.appendingPathComponent(".config/karabiner/karabiner.json").resolvingSymlinksInPath()
    private let cli = "/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli"
    @State private var document: [String: Any] = [:]
    @State private var original: Data?
    @State private var profiles: [[String: Any]] = []
    @State private var selected = 0
    @State private var active = 0
    @State private var ruleText = "[]"
    @State private var from = ""
    @State private var to = ""
    @State private var message = ""
    @State private var busy = false
    @State private var ready = false

    var body: some View {
        Page("Keys") {
            if profiles.indices.contains(selected) {
                Picker("Edit profile", selection: Binding(get: { selected }, set: select)) {
                    ForEach(profiles.indices, id: \.self) { i in Text((profiles[i]["name"] as? String) ?? "Profile \(i + 1)").tag(i) }
                }
                TextField("Profile name", text: Binding(get: { profiles[selected]["name"] as? String ?? "" }, set: { profiles[selected]["name"] = $0 }))
                    .textFieldStyle(.roundedBorder)
                Button(active == selected ? "Active profile" : "Make active on apply") { active = selected }
                    .disabled(active == selected)
                GroupBox("Simple modifications") {
                    VStack(alignment: .leading) {
                        ForEach(Array(simple.indices), id: \.self) { index in
                            let mapping = simple[index]
                            HStack {
                                Text(label(mapping["from"]))
                                Image(systemName: "arrow.right")
                                Text(label(mapping["to"]))
                                Spacer()
                                Button("Remove") { var rows = simple; rows.remove(at: index); profiles[selected]["simple_modifications"] = rows }
                            }.font(.system(.body, design: .monospaced))
                        }
                        HStack {
                            TextField("From key_code", text: $from)
                            TextField("To key_code", text: $to)
                            Button("Add mapping", action: addMapping).disabled(from.isEmpty || to.isEmpty)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
                }
                GroupBox("Complex rules") {
                    TextEditor(text: $ruleText).font(.system(.body, design: .monospaced)).frame(minHeight: 180)
                }
            }
            HStack {
                Button("Add profile") {
                    guard cacheRules() else { return }
                    profiles.append(["name": "Profile \(profiles.count + 1)", "simple_modifications": [], "complex_modifications": ["rules": []]])
                    selected = profiles.count - 1
                    loadRules()
                }.disabled(!ready)
                Button("Save and apply", action: apply).buttonStyle(.borderedProminent).disabled(!ready || busy || profiles.isEmpty)
                Button("Reload from disk", action: load)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
        }.task { load() }
    }

    private var simple: [[String: Any]] {
        guard profiles.indices.contains(selected) else { return [] }
        return profiles[selected]["simple_modifications"] as? [[String: Any]] ?? []
    }

    private func label(_ value: Any?) -> String {
        if let mapping = value as? [String: String], let key = mapping["key_code"] { return key }
        if let target = value as? [[String: String]], let first = target.first?["key_code"], target.count == 1 { return first }
        if let value, let data = try? ConfigEdit.json(value) { return String(decoding: data, as: UTF8.self) }
        return "—"
    }

    private func addMapping() {
        let source = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !target.isEmpty else { return }
        guard !simple.contains(where: { ($0["from"] as? [String: String])?["key_code"] == source }) else {
            message = "A mapping already exists for " + source
            return
        }
        profiles[selected]["simple_modifications"] = simple + [["from": ["key_code": source], "to": [["key_code": target]]]]
        from = ""; to = ""
    }

    private func load() {
        do {
            original = FileManager.default.fileExists(atPath: path.path) ? try Data(contentsOf: path) : nil
            if let original {
                guard let object = try JSONSerialization.jsonObject(with: original) as? [String: Any],
                      let rows = object["profiles"] as? [[String: Any]] else { throw HubError("Expected a Karabiner JSON document with profiles.") }
                document = object
                profiles = rows
            } else {
                document = [:]
                profiles = [["name": "Default profile", "selected": true]]
            }
            active = profiles.firstIndex { $0["selected"] as? Bool == true } ?? 0
            selected = active
            loadRules()
            ready = true
            message = original == nil ? "A new Karabiner config will be created on apply." : ""
        } catch { ready = false; message = error.localizedDescription }
    }

    private func loadRules() {
        guard profiles.indices.contains(selected) else { ruleText = "[]"; return }
        let complex = profiles[selected]["complex_modifications"] as? [String: Any]
        ruleText = (try? ConfigEdit.json(complex?["rules"] ?? [])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private func cacheRules() -> Bool {
        guard profiles.indices.contains(selected) else { return true }
        do {
            guard let rules = try JSONSerialization.jsonObject(with: Data(ruleText.utf8)) as? [[String: Any]],
                  rules.allSatisfy({ $0["description"] is String && $0["manipulators"] is [[String: Any]] }) else {
                throw HubError("Complex rules must be a JSON array with descriptions and manipulators.")
            }
            var complex = profiles[selected]["complex_modifications"] as? [String: Any] ?? [:]
            complex["rules"] = rules
            profiles[selected]["complex_modifications"] = complex
            return true
        } catch { message = error.localizedDescription; return false }
    }

    private func select(_ i: Int) {
        guard cacheRules() else { return }
        selected = i
        loadRules()
    }

    private func apply() {
        guard cacheRules(), profiles.indices.contains(active) else { return }
        let names = profiles.map { ($0["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard names.allSatisfy({ !$0.isEmpty }), Set(names).count == names.count else { message = "Profiles need unique, nonempty names."; return }
        for i in profiles.indices { profiles[i]["name"] = names[i]; profiles[i]["selected"] = i == active }
        document["profiles"] = profiles
        do {
            let data = try ConfigEdit.json(document)
            try ConfigEdit.write(data, original: original, to: path)
            original = data
            busy = true
            let profile = names[active]
            Task {
                defer { busy = false }
                do { _ = try await Commands.run([cli, "--select-profile", profile], timeout: 8); message = "Saved and selected " + profile + "." }
                catch { message = "Saved. Karabiner CLI reported: " + error.localizedDescription }
            }
        } catch { message = error.localizedDescription }
    }
}

struct WindowsView: View {
    let visible: Bool
    @State private var loaded = false
    @State private var path = HubPaths.home.appendingPathComponent(".aerospace.toml").resolvingSymlinksInPath()
    @State private var config = ""
    @State private var original: Data?
    @State private var message = ""
    @State private var live = ""
    @State private var busy = false
    @State private var layout = "tiles"
    @State private var gap = ""

    var body: some View {
        Page("Windows") {
            HStack {
                Picker("Root layout", selection: $layout) {
                    Text("Tiles").tag("tiles")
                    Text("Accordion").tag("accordion")
                }.frame(width: 235)
                Button("Set layout") { setLayout() }
            }
            HStack {
                TextField("Uniform inner gap", text: $gap).frame(width: 150)
                Button("Set inner gap") { setGap() }.disabled(gap.isEmpty)
            }
            Text("Edit key bindings, per-monitor gaps and workspace assignments in AeroSpace TOML.")
                .foregroundStyle(.secondary)
            TextEditor(text: $config)
                .font(.system(.body, design: .monospaced)).frame(minHeight: 230).border(.quaternary)
            HStack {
                Button("Save and reload", action: apply).buttonStyle(.borderedProminent).disabled(busy || config.isEmpty)
                Button("Reload from disk", action: load).disabled(busy)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
            GroupBox("Live workspaces and windows") {
                Text(live.isEmpty ? "Checking AeroSpace…" : live)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: visible) {
            guard visible else { return }
            if !loaded {
                await discover()
                load()
                loaded = true
            }
            while !Task.isCancelled {
                await list()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func discover() async {
        if let result = try? await Commands.run(["aerospace", "config", "--config-path"], timeout: 3) {
            let candidate = result.trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.hasPrefix("/") { path = URL(fileURLWithPath: candidate).resolvingSymlinksInPath() }
        }
    }

    private func load() {
        do {
            original = FileManager.default.fileExists(atPath: path.path) ? try Data(contentsOf: path) : nil
            config = original.map { String(decoding: $0, as: UTF8.self) } ?? ""
            layout = config.range(of: #"(?m)^default-root-container-layout\s*=\s*['"]accordion['"]"#, options: .regularExpression) == nil ? "tiles" : "accordion"
            message = original == nil ? "No config at \(path.path)." : ""
        } catch { message = error.localizedDescription }
    }

    private func setLayout() {
        let row = "default-root-container-layout = " + Manifest.literal(layout)
        if let range = config.range(of: #"(?m)^\s*default-root-container-layout[ \t]*=.*$"#, options: .regularExpression) {
            config.replaceSubrange(range, with: row)
        } else { config = row + "\n" + config }
    }

    private func setGap() {
        guard let value = Int(gap), (0...100).contains(value) else {
            message = "Enter an inner gap from 0 to 100."
            return
        }
        let lines = config.components(separatedBy: "\n")
        guard !lines.contains(where: {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line.hasPrefix("[gaps") || (line.hasPrefix("gaps.inner.") && line.contains("["))
        }) else {
            message = "Edit the existing gaps table or per-monitor rules in TOML."
            return
        }
        for axis in ["horizontal", "vertical"] {
            let row = "gaps.inner.\(axis) = \(value)"
            let pattern = #"(?m)^[ \t]*gaps\.inner\."# + axis + #"[ \t]*=.*$"#
            if let range = config.range(of: pattern, options: .regularExpression) {
                config.replaceSubrange(range, with: row)
            } else { config = row + "\n" + config }
        }
        message = ""
    }

    private func list() async {
        do {
            let spaces = try await Commands.run(["aerospace", "list-workspaces", "--all"], timeout: 4)
            let windows = try await Commands.run(["aerospace", "list-windows", "--all", "--format", "%{workspace} | %{app-name} | %{window-title}"], timeout: 4)
            live = "Workspaces  " + spaces.split(separator: "\n").joined(separator: " · ") + "\n\n" + windows
        } catch { live = "AeroSpace unavailable. " + error.localizedDescription }
    }

    private func apply() {
        busy = true
        let draft = config
        let previous = original
        let data = Data(draft.utf8)
        Task {
            defer { busy = false }
            do {
                try ConfigEdit.write(data, original: previous, to: path)
                original = data
                _ = try await Commands.run(["aerospace", "reload-config", "--no-gui"], timeout: 10)
                message = "Saved and reloaded."
                await list()
            } catch { message = error.localizedDescription }
        }
    }
}

struct WhitneyView: View {
    @ObservedObject var hub: Hub
    var body: some View {
        Page("Whitney") {
            HStack(spacing: 18) {
                CollectionIcon(code: "court:whitney", fallback: "cup.and.saucer", size: 78)
                VStack(alignment: .leading, spacing: 5) {
                    Text("WHITNEY").font(.system(.title, design: .monospaced).bold())
                    Text("KEEP-AWAKE WATCHDOG").font(.caption.monospaced().bold()).tracking(2)
                }
                Spacer()
            }
            .foregroundStyle(Color(hubHex: "#DEC7FF", fallback: .white))
            .padding(18)
            .background(Color(hubHex: "#251B32", fallback: .black), in: RoundedRectangle(cornerRadius: 10))
            if let module = hub.modules.first(where: { $0.id == "whitney" }) {
                HStack {
                    Health(state: hub.states[module.id])
                    Text(hub.states[module.id] ?? "Idle")
                    Spacer()
                    Button("Keep awake") { hub.whitney("start", module: module) }
                    Button("Allow sleep") { hub.whitney("stop", module: module) }
                    Button("Refresh status") { hub.whitney("status", module: module) }
                }.disabled(hub.busy.contains(module.id))
                SchemaView(hub: hub, module: module)
                Text("Schedule hours use local time and run while Hub is open. Equal hours disable the schedule.").foregroundStyle(.secondary)
                Text(hub.notices["Whitney"] ?? "No status yet.").font(.system(.body, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
}
