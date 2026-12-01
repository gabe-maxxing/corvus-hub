import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct StudioAppearance {
    var name = "Corvus Hub"
    var accent = "#53DDA1"
    var background = "#101820"
    var font = "Menlo"
    var icon = "court:crow"

    init(_ raw: String) {
        let config = try? Manifest(raw)
        name = config?.read(String.self, "name", section: "studio") ?? name
        accent = config?.read(String.self, "accent", section: "studio") ?? accent
        background = config?.read(String.self, "background", section: "studio") ?? background
        font = config?.read(String.self, "font", section: "studio") ?? font
        icon = config?.read(String.self, "icon", section: "studio") ?? icon
    }

    var tint: Color { Color(hubHex: accent, fallback: .mint) }
    var dockIcon: NSImage? {
        SpriteFiles.image(icon) ?? NSImage(systemSymbolName: icon, accessibilityDescription: name)
    }

    @MainActor func save(in hub: Hub) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              SpriteFiles.hex(accent) != nil, SpriteFiles.hex(background) != nil,
              font.isEmpty || NSFont(name: font, size: 13) != nil,
              dockIcon != nil else { throw HubError("Enter a name, installed font, valid colors and an existing icon.") }
        let fields = ["name": name, "accent": accent, "background": background, "font": font, "icon": icon]
        try hub.updateStudio(fields.mapValues(Manifest.literal))
    }
}

struct WorkspaceMachine: Codable, Identifiable {
    var id = UUID()
    var name: String
    var path: String

    @MainActor func start() async throws {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { throw HubError("The machine shortcut no longer exists.") }
        if url.pathExtension.lowercased() == "app" {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        guard url.pathExtension.lowercased() == "vmx" else { throw HubError("Choose a VMware .vmx file or the Corvus OS app.") }
        let runner = "/Applications/VMware Fusion.app/Contents/Library/vmrun"
        guard FileManager.default.isExecutableFile(atPath: runner) else { throw HubError("VMware Fusion is unavailable.") }
        _ = try await Commands.run([runner, "-T", "fusion", "start", path, "gui"], timeout: 45)
        if let fusion = NSRunningApplication.runningApplications(withBundleIdentifier: "com.vmware.fusion").first {
            fusion.activate(options: [])
        }
    }

    static func read(_ raw: String) -> [Self] {
        let config = try? Manifest(raw)
        let entries = config?.read([String].self, "machines", section: "studio") ?? []
        return entries.compactMap { try? JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
    }
}

struct OSVariant: Codable {
    var name = ""
    var accent = "#53DDA1"
    var background = "#101820"
    var court: [String] = []

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 80,
              SpriteFiles.hex(accent) != nil, SpriteFiles.hex(background) != nil,
              court.count <= 16, court.allSatisfy({ !$0.isEmpty && $0.count <= 80 && StudioArt.plain($0) == $0 && !$0.contains(where: \.isNewline) }),
              StudioArt.plain(name) == name, !name.contains(where: \.isNewline) else {
            throw HubError("Use a name, two hex colors and up to 16 Court characters.")
        }
    }

    func export(from source: URL?, to destination: URL) async throws {
        try validate()
        let files = FileManager.default
        guard !files.fileExists(atPath: destination.path) else { throw HubError("Choose a new destination folder.") }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".corvus-" + UUID().uuidString)
        try files.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: temporary) }
        if let source {
            let archive = temporary.appendingPathComponent("source.zip")
            let checkout = temporary.appendingPathComponent("checkout", isDirectory: true)
            try files.createDirectory(at: checkout, withIntermediateDirectories: false)
            _ = try await Commands.run(["/usr/bin/git", "archive", "--format=zip", "--output=" + archive.path, "HEAD"], in: source)
            _ = try await Commands.run(["/usr/bin/ditto", "-x", "-k", archive.path, checkout.path])
            let branding = checkout.appendingPathComponent("corvus-variant")
            guard !files.fileExists(atPath: branding.path) else { throw HubError("The source already contains corvus-variant.") }
            try write(to: branding)
            try applyNoctisBranding(in: checkout)
            try files.moveItem(at: checkout, to: destination)
        } else {
            let blueprint = temporary.appendingPathComponent("blueprint")
            try write(to: blueprint)
            try files.moveItem(at: blueprint, to: destination)
        }
    }

    private func applyNoctisBranding(in checkout: URL) throws {
        let consoleURL = checkout.appendingPathComponent("src/console.rs")
        let shellURL = checkout.appendingPathComponent("src/shell.rs")
        let root = checkout.resolvingSymlinksInPath().path + "/"
        guard [consoleURL, shellURL].allSatisfy({
            $0.resolvingSymlinksInPath().path.hasPrefix(root) &&
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }),
              let console = try? String(contentsOf: consoleURL, encoding: .utf8),
              let shell = try? String(contentsOf: shellURL, encoding: .utf8),
              console.contains("self.big_text(\"CORVUS\", title_x, 14, 4, GOLD);"),
              console.contains("const BACKGROUND: u32 = 0x0c0a10;"),
              console.contains("const GOLD: u32 = 0xffd166;"),
              shell.contains("Corvus OS 0.2 | Rust bare metal"),
              shell.contains("\"crow\" => banner(),") else { return }
        let display = String(name.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " " || $0 == "-") }.prefix(16))
        let rustConsole = console
            .replacingOccurrences(of: "self.big_text(\"CORVUS\", title_x, 14, 4, GOLD);",
                                  with: "self.big_text(\"\(display.isEmpty ? "CORVUS" : display)\", title_x, 14, 4, GOLD);")
            .replacingOccurrences(of: "const BACKGROUND: u32 = 0x0c0a10;", with: "const BACKGROUND: u32 = 0x" + background.dropFirst() + ";")
            .replacingOccurrences(of: "const GOLD: u32 = 0xffd166;", with: "const GOLD: u32 = 0x" + accent.dropFirst() + ";")
        let courtLine = court.isEmpty ? "The Court is empty." : court.joined(separator: " | ")
        let rustShell = shell
            .replacingOccurrences(of: "Corvus OS 0.2 | Rust bare metal", with: rustContent(name) + " | Rust bare metal")
            .replacingOccurrences(of: "C O R V U S", with: rustContent(name))
            .replacingOccurrences(of: "help  about  crow  clear", with: "help  about  crow  court  clear")
            .replacingOccurrences(of: "\"crow\" => banner(),",
                                  with: "\"crow\" => banner(),\n        \"court\" => print(\"" + rustContent(courtLine) + "\\n\"),")
        try HubPaths.write(rustConsole, to: consoleURL)
        try HubPaths.write(rustShell, to: shellURL)
    }

    private func rustContent(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func write(to folder: URL) throws {
        var config = try Manifest()
        config.set("name", name)
        config.set("accent", accent)
        config.set("background", background)
        config.set("court", court)
        let requested = Set(court.map { $0.lowercased().replacingOccurrences(of: " ", with: "-") + ".sprite.json" })
        let assets = SpriteFiles.snapshot().filter { requested.contains($0.key) }
        if !assets.isEmpty {
            let directory = folder.appendingPathComponent("court", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (file, data) in assets { try data.write(to: directory.appendingPathComponent(file), options: .atomic) }
            config.set("court_sprites", assets.keys.sorted().map { "court/" + $0 })
        }
        try HubPaths.write(config.source, to: folder.appendingPathComponent("branding.toml"))
    }
}

enum StudioArt {
    static func terminalProfile(_ appearance: StudioAppearance) throws -> Data {
        guard let background = SpriteFiles.hex(appearance.background), let text = SpriteFiles.hex(appearance.accent),
              let font = NSFont(name: appearance.font, size: 13) else { throw HubError("Choose valid colors and an installed font.") }
        let profile: [String: Any] = [
            "name": appearance.name, "type": "Window Settings", "ProfileCurrentVersion": 2.07,
            "BackgroundColor": try NSKeyedArchiver.archivedData(withRootObject: background, requiringSecureCoding: true),
            "TextColor": try NSKeyedArchiver.archivedData(withRootObject: text, requiringSecureCoding: true),
            "CursorColor": try NSKeyedArchiver.archivedData(withRootObject: text, requiringSecureCoding: true),
            "Font": try NSKeyedArchiver.archivedData(withRootObject: font, requiringSecureCoding: true)
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }

    static func plain(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) })
    }

    static func render(_ pixels: [String]) -> String {
        guard pixels.count == 1024 else { return "" }
        return stride(from: 0, to: 32, by: 2).map { y in
            (0..<32).map { x in
                let upper = rgb(pixels[y * 32 + x])
                let lower = rgb(pixels[(y + 1) * 32 + x])
                switch (upper, lower) {
                case let (a?, b?): return "\u{1B}[38;2;\(a);48;2;\(b)m▀\u{1B}[0m"
                case let (a?, nil): return "\u{1B}[38;2;\(a)m▀\u{1B}[0m"
                case let (nil, b?): return "\u{1B}[38;2;\(b)m▄\u{1B}[0m"
                default: return " "
                }
            }.joined()
        }.joined(separator: "\n") + "\n"
    }

    private static func rgb(_ value: String) -> String? {
        guard SpriteFiles.hex(value) != nil, let n = UInt32(value.dropFirst(), radix: 16) else { return nil }
        return "\(n >> 16);\((n >> 8) & 255);\(n & 255)"
    }
}

struct StudioView: View {
    @ObservedObject var hub: Hub
    @State private var appearance = StudioAppearance("")
    @State private var message = ""
    @State private var banner = "C O R V U S"
    @State private var sprite = ""
    @State private var spriteFiles: [String] = []

    var body: some View {
        Page("Corvus Studio") {
            VStack(alignment: .leading, spacing: 9) {
                Text(appearance.name).font(.system(size: 28, weight: .bold, design: .monospaced))
                Text(banner).font(appearance.font.isEmpty ? .system(.title3, design: .monospaced) : .custom(appearance.font, size: 15))
            }
            .foregroundStyle(appearance.tint).padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hubHex: appearance.background, fallback: .black), in: RoundedRectangle(cornerRadius: 12))

            GroupBox("Appearance") {
                VStack(alignment: .leading) {
                    HStack {
                        Button("Nightfall") { palette("#53DDA1", "#101820") }
                        Button("Amber") { palette("#FFBB54", "#211506") }
                        Button("Paper") { palette("#224960", "#F5EDD9") }
                    }
                    TextField("Hub name", text: $appearance.name)
                    TextField("Font", text: $appearance.font)
                    HStack {
                        TextField("Dock icon · SF Symbol, court:crow or sprite:file", text: $appearance.icon)
                        Menu("Choose icon") {
                            Menu("Corvus Court") {
                                ForEach(CourtArt.names, id: \.self) { name in
                                    Button(name.capitalized) { appearance.icon = "court:" + name }
                                }
                            }
                            ForEach(spriteFiles, id: \.self) { file in
                                Button(file) { appearance.icon = "sprite:" + file }
                            }
                            Button("Import PNG or GIF…") {
                                do { if let icon = try SpriteFiles.importImage() { appearance.icon = icon } }
                                catch { message = error.localizedDescription }
                            }
                        }
                    }
                    ColorPicker("Accent", selection: color($appearance.accent), supportsOpacity: false)
                    ColorPicker("Background", selection: color($appearance.background), supportsOpacity: false)
                    Button("Apply to Hub") { do { try appearance.save(in: hub); message = "Appearance saved." } catch { message = error.localizedDescription } }
                }.textFieldStyle(.roundedBorder)
            }

            GroupBox("Terminal") {
                VStack(alignment: .leading) {
                    Button("Export Apple Terminal profile") { exportTerminal() }
                    TextField("Banner", text: $banner, axis: .vertical)
                    HStack {
                        Button("Copy banner") { copy(StudioArt.plain(banner)) }
                        Button("Export banner") { write(StudioArt.plain(banner), name: "corvus.txt") }
                    }
                    Picker("Sprite for terminal art", selection: $sprite) {
                        Text("Choose a saved pixel sprite").tag("")
                        ForEach(spriteFiles, id: \.self) { Text($0).tag($0) }
                    }
                    if let image = SpriteFiles.image("sprite:" + sprite) {
                        Image(nsImage: image).resizable().interpolation(.none).frame(width: 96, height: 96)
                            .accessibilityLabel("Selected sprite preview")
                    }
                    Button("Export color ANSI art") { exportSprite() }.disabled(sprite.isEmpty)
                    Button("Open sprite editor") { hub.requestPage(.sprites) }
                }.textFieldStyle(.roundedBorder)
            }
            if !message.isEmpty { Text(message).textSelection(.enabled).foregroundStyle(.secondary) }
        }.onAppear {
            appearance = StudioAppearance(hub.themeText)
            spriteFiles = ((try? FileManager.default.contentsOfDirectory(atPath: SpriteFiles.folder.path)) ?? [])
                .filter { $0.hasSuffix(".sprite.json") }.sorted()
        }
    }

    private func palette(_ accent: String, _ background: String) {
        appearance.accent = accent
        appearance.background = background
    }

    private func color(_ value: Binding<String>) -> Binding<Color> {
        Binding(get: { Color(hubHex: value.wrappedValue, fallback: .black) },
                set: { value.wrappedValue = colorHex($0) })
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "Copied."
    }

    private func write(_ text: String, name: String) {
        save(Data(text.utf8), name: name)
    }

    private func save(_ data: Data, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic); message = "Saved " + url.lastPathComponent }
        catch { message = error.localizedDescription }
    }

    private func exportTerminal() {
        do { try save(StudioArt.terminalProfile(appearance), name: "Corvus.terminal") }
        catch { message = error.localizedDescription }
    }

    private func exportSprite() {
        do {
            guard let url = SpriteFiles.url(sprite),
                  let pixels = try JSONDecoder().decode(PixelSprite.self, from: Data(contentsOf: url)).frames.first,
                  pixels.count == 1024 else { throw HubError("Choose a valid 32×32 sprite.") }
            write(StudioArt.render(pixels), name: "corvus.ans")
        } catch { message = error.localizedDescription }
    }
}

struct MachinesView: View {
    @ObservedObject var hub: Hub
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        Page("Machines") {
            let machines = WorkspaceMachine.read(hub.themeText)
            let config = try? Manifest(hub.themeText)
            let primary = config?.read(String.self, "corvus_machine", section: "studio")
            if let machine = machines.first(where: { $0.id.uuidString == primary }) {
                Button("Enter Corvus OS") { open(machine) }.buttonStyle(.borderedProminent).disabled(busy)
            }
            HStack {
                Button("Add VMware or Corvus OS app…") { add() }
                Link("Open Corvus OS web edition", destination: URL(string: "https://gabe-maxxing.github.io/corvus-noctis/app/")!)
            }
            ForEach(machines) { machine in
                HStack {
                    Label(machine.name, systemImage: "desktopcomputer")
                    Spacer()
                    Button("Open") { open(machine) }.disabled(busy)
                    if machine.id.uuidString == primary {
                        Text("Corvus OS").foregroundStyle(.secondary)
                    } else {
                        Button("Set as Corvus OS") {
                            do { try hub.updateStudio(["corvus_machine": Manifest.literal(machine.id.uuidString)]) }
                            catch { message = error.localizedDescription }
                        }
                    }
                    Button("Remove shortcut") { persist(WorkspaceMachine.read(hub.themeText).filter { $0.id != machine.id }) }
                }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
        }
    }

    private func open(_ machine: WorkspaceMachine) {
        busy = true
        Task {
            defer { busy = false }
            do { try await machine.start(); message = "Opened " + machine.name }
            catch { message = error.localizedDescription }
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "vmx"), .applicationBundle].compactMap { $0 }
        panel.prompt = "Add shortcut"
        guard panel.runModal() == .OK, let url = panel.url, ["vmx", "app"].contains(url.pathExtension.lowercased()) else { return }
        let current = WorkspaceMachine.read(hub.themeText)
        guard !current.contains(where: { $0.path == url.path }) else { return }
        persist(current + [WorkspaceMachine(name: url.deletingPathExtension().lastPathComponent, path: url.path)])
    }

    private func persist(_ machines: [WorkspaceMachine]) {
        do {
            let entries = try machines.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
            try hub.updateStudio(["machines": Manifest.literal(entries)])
        } catch { message = error.localizedDescription }
    }
}

struct OSForgeView: View {
    @ObservedObject var hub: Hub
    @State private var prompt = ""
    @State private var variant = OSVariant()
    @State private var court = ""
    @State private var source: URL?
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        Page("OS Forge") {
            Text("Create a branding blueprint, or export it alongside a copy of a Git repository’s committed files.")
                .foregroundStyle(.secondary)
            TextField("Describe a name, palette and Court", text: $prompt, axis: .vertical)
            Button("Draft from prompt") {
                work {
                    variant = try await hub.brain.draftOSVariant(prompt)
                    court = variant.court.joined(separator: ", ")
                    message = "Draft ready. Review the fields before exporting."
                }
            }.disabled(busy || hub.brain.active || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            TextField("Name", text: $variant.name)
            TextField("Accent hex", text: $variant.accent)
            TextField("Background hex", text: $variant.background)
            TextField("Court characters, comma-separated", text: $court)
            HStack {
                Button("Choose source repository…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK { source = panel.url }
                }
                if let source {
                    Text(source.lastPathComponent)
                    Button("Clear source") { self.source = nil }
                }
            }
            Button(source == nil ? "Export blueprint…" : "Export source variant…") {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "OS Variant"
                guard panel.runModal() == .OK, let destination = panel.url else { return }
                let base = source
                var draft = variant
                draft.court = court.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                work {
                    try await draft.export(from: base, to: destination)
                    message = "Exported " + destination.lastPathComponent
                }
            }.disabled(busy)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
        }.textFieldStyle(.roundedBorder)
    }

    private func work(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch { message = error.localizedDescription }
        }
    }
}
