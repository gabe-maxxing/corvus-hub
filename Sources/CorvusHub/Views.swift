import SwiftUI

enum HubPage: String, CaseIterable, Identifiable {
    case focus = "Focus"
    case github = "GitHub"
    case workspace = "Workspace", notifications = "Notifications"
    case studio = "Studio", machines = "Machines", osForge = "OS Forge"
    case folders = "Folders", sprites = "Sprites"
    case menuSettings = "Menu Bar", menuSetup = "Setup", notes = "Notes", reminders = "Reminders", forge = "App Forge"
    case accounts = "Accounts"
    case chat = "Orchestrator", graph = "Graph", credits = "Credits", experiments = "Crow experiments"
    case hud = "HUD", modules = "Modules", keys = "Keys", windows = "Windows"
    case whitney = "Whitney", harrie = "Harrie", presence = "Presence", add = "Add module", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .focus: return "scope"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .workspace: return "rectangle.grid.2x2"
        case .notifications: return "bell.slash"
        case .studio: return "paintpalette"
        case .machines: return "desktopcomputer"
        case .osForge: return "shippingbox.and.arrow.backward"
        case .folders: return "folder"
        case .sprites: return "paintbrush.pointed"
        case .menuSettings: return "menubar.rectangle"
        case .menuSetup: return "checklist"
        case .notes: return "note.text"
        case .reminders: return "checklist"
        case .forge: return "hammer"
        case .chat: return "bubble.left.and.bubble.right"
        case .graph: return "point.3.connected.trianglepath.dotted"
        case .accounts: return "person.crop.rectangle.stack"
        case .credits: return "gauge.with.dots.needle.67percent"
        case .experiments: return "flask"
        case .hud: return "waveform.path.ecg"
        case .modules: return "shippingbox"
        case .keys: return "keyboard"
        case .windows: return "macwindow.on.rectangle"
        case .harrie: return "personalhotspot"
        case .whitney: return "cup.and.saucer"
        case .presence: return "music.note"
        case .add: return "plus.app"
        case .settings: return "gearshape"
        }
    }
}

struct HubWindow: View {
    @ObservedObject var hub: Hub
    @Environment(\.openWindow) private var openWindow
    @State private var page: HubPage? = .workspace
    @State private var selectedModule: String?
    @State private var customizePage: String?
    @AppStorage("sidebar.collapsed") private var collapsedGroups = ""

    var body: some View {
        NavigationSplitView {
            List(selection:$page) {
                FolderSidebar(shelf: hub.shelf, expanded: expanded("Collections"))
                let pinned = ordered(HubPage.allCases).filter { hub.shelf.style("page:" + $0.rawValue).pinned }
                if !pinned.isEmpty {
                    DisclosureGroup("Pinned", isExpanded: expanded("Pinned")) { ForEach(pinned) { row($0) } }
                }
                ForEach(groups, id: \.title) { group in
                    let pages = ordered(group.pages).filter { !pinned.contains($0) }
                    let watchdogs = group.title == "System" ? availableWatchdogs(excluding: pinned) : []
                    if !pages.isEmpty || !watchdogs.isEmpty {
                        DisclosureGroup(group.title, isExpanded: expanded(group.title)) {
                            if !watchdogs.isEmpty {
                                DisclosureGroup("Watch Dogs", isExpanded: expanded("System/Watchdogs")) {
                                    DisclosureGroup("Watch Dog Monitors", isExpanded: expanded("System/Watchdogs/Monitors")) {
                                        ForEach(watchdogs, id: \.title) { subgroup in
                                            DisclosureGroup(subgroup.title, isExpanded: expanded("System/Watchdogs/" + subgroup.title)) {
                                                ForEach(subgroup.pages) { row($0) }
                                            }
                                        }
                                    }
                                }
                            }
                            ForEach(pages) { row($0) }
                        }
                    }
                }
            }
            .navigationTitle(StudioAppearance(hub.themeText).name)
            .navigationSplitViewColumnWidth(min: 155, ideal: 175)
        } detail: {
            ZStack {
                Color(hubHex: StudioAppearance(hub.themeText).background, fallback: .clear)
                    .opacity(0.13).ignoresSafeArea()
                detail
                KeysView()
                    .opacity(page == .keys ? 1 : 0)
                    .allowsHitTesting(page == .keys)
                    .accessibilityHidden(page != .keys)
                WindowsView(visible: page == .windows)
                    .opacity(page == .windows ? 1 : 0)
                    .allowsHitTesting(page == .windows)
                    .accessibilityHidden(page != .windows)
            }
        }
        .tint(StudioAppearance(hub.themeText).tint)
        .onAppear {
            let open=openWindow
            hub.revealWindow={ open(id:"hub") }
            if let requested=hub.requestedPage { page=requested; hub.requestedPage=nil }
            if let requested=hub.requestModule { selectedModule=requested;hub.requestModule=nil }
        }
        .onChange(of:hub.requestModule) { _,requested in
            if let requested { selectedModule=requested;hub.requestModule=nil }
        }
        .sheet(isPresented:Binding(get:{customizePage != nil},set:{if !$0 {customizePage=nil}})) {
            if let customizePage { StyleEditor(shelf:hub.shelf,reference:customizePage).id(customizePage) }
        }
        .onChange(of:hub.requestedPage) { _, requested in
            if let requested { page=requested; hub.requestedPage=nil }
        }
    }

    private func expanded(_ name: String) -> Binding<Bool> {
        Binding {
            !collapsedGroups.split(separator: "|").contains(Substring(name))
        } set: { isExpanded in
            var closed = Set(collapsedGroups.split(separator: "|").map(String.init))
            if isExpanded { closed.remove(name) } else { closed.insert(name) }
            collapsedGroups = closed.sorted().joined(separator: "|")
        }
    }

    private var groups: [(title: String, pages: [HubPage])] {
        [
            ("Command", [.focus, .chat, .graph, .credits, .experiments, .hud]),
            ("Create", [.studio, .sprites, .forge, .osForge]),
            ("Workspace", [.workspace, .github, .folders, .notes, .reminders]),
            ("System", [.machines, .modules, .keys, .windows, .whitney, .presence, .add]),
            ("Preferences", [.notifications, .menuSettings, .menuSetup, .settings])
        ]
    }

    private func availableWatchdogs(excluding pinned: [HubPage]) -> [(title: String, pages: [HubPage])] {
        let groups: [(title: String, pages: [HubPage])] = [
            ("AI Agents", [.accounts]),
            ("Wi-Fi Connection", [.harrie])
        ]
        return groups.compactMap { group in
            let pages = ordered(group.pages).filter { !pinned.contains($0) }
            return pages.isEmpty ? nil : (group.title, pages)
        }
    }

    private func ordered(_ pages: [HubPage]) -> [HubPage] {
        pages.filter { !hub.shelf.style("page:" + $0.rawValue).hidden }.sorted {
            let left = hub.shelf.style("page:" + $0.rawValue).order
            let right = hub.shelf.style("page:" + $1.rawValue).order
            return left == right ? pages.firstIndex(of: $0)! < pages.firstIndex(of: $1)! : left < right
        }
    }

    private func row(_ item: HubPage) -> some View {
        let ref = "page:" + item.rawValue
        let characterIcons: [HubPage: String] = [.harrie: "court:harrie", .whitney: "court:whitney", .accounts: "court:corvus"]
        let fallback = CollectionItem(id: ref, name: item == .harrie ? "Harrie 0 · Wi-Fi" : item.rawValue,
                                      icon: characterIcons[item] ?? item.icon)
        return StyledCollectionLabel(item: hub.shelf.item(ref, catalog: [fallback]), style: hub.shelf.style(ref))
            .tag(item)
            .draggable("corvus-folder:" + Manifest.literal(["member": ref]))
            .contextMenu { Button("Customize…") { customizePage = ref } }
    }

    @ViewBuilder private var detail: some View {
        switch page ?? .chat {
        case .focus: FocusView(bar: hub.menuBar, hub: hub)
        case .github: GitHubWorkspace(hub: hub)
        case .workspace: WorkspaceLaunchView(hub: hub)
        case .notifications: NotificationManagerView(hub: hub)
        case .studio: StudioView(hub: hub)
        case .machines: MachinesView(hub: hub)
        case .osForge: OSForgeView(hub: hub)
        case .folders: CollectionPage(hub:hub,shelf:hub.shelf)
        case .sprites: SpriteEditor()
        case .menuSettings: MenuSettingsView(bar:hub.menuBar)
        case .menuSetup: MenuSetupView()
        case .notes: PersonalView(sync:hub.personal,brain:hub.brain,kind:"note")
        case .reminders: PersonalView(sync:hub.personal,brain:hub.brain,kind:"reminder")
        case .forge: ForgeView(hub:hub)
        case .chat: BrainChatView(brain:hub.brain)
        case .graph: GraphView(brain:hub.brain)
        case .accounts: AgentAccountsView(hub: hub, brain: hub.brain)
        case .credits: UsageView(brain:hub.brain)
        case .experiments: ExperimentsView(brain:hub.brain)
        case .hud:
            HUDDetails(hub: hub)
                .padding(22)
                .font(.custom(hub.theme.font, size: 12))
                .foregroundStyle(Color(hubHex: hub.theme.green, fallback: .green))
                .background(.black)
        case .modules: ModuleList(hub: hub, selection: $selectedModule)
        case .keys, .windows: Color.clear
        case .harrie: HarrieView(hub: hub)
        case .whitney: WhitneyView(hub: hub)
        case .presence:
            Page("Presence") {
                Text("Discord publishing and macOS Now Playing are unavailable in v0.1.").foregroundStyle(.secondary)
                if let module = hub.modules.first(where: { $0.id == "presence" }) {
                    SchemaView(hub: hub, module: module)
                }
            }
        case .add: AddModuleView(hub: hub)
        case .settings: SettingsView(hub: hub)
        }
    }
}

struct Page<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.largeTitle.bold())
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(26)
        }
    }
}

struct ModuleList: View {
    @ObservedObject var hub: Hub
    @Binding var selection: String?

    var body: some View {
        HSplitView {
            List(hub.modules, selection: $selection) { module in
                HStack {
                    Health(state: hub.states[module.id])
                    Text(module.name)
                    Spacer()
                    Text(module.version).foregroundStyle(.secondary).font(.caption.monospaced())
                }.tag(module.id)
            }
            .frame(minWidth: 155, idealWidth: 190, maxWidth: 265)
            if let module = hub.modules.first(where: { $0.id == selection }) {
                ModuleDetail(hub: hub, module: module).id(module.id).frame(minWidth: 370)
            } else {
                Page("Modules") {
                    Button("Reload manifests") { hub.reload() }
                    ForEach(hub.issues, id: \.self) { Text($0).foregroundStyle(.red).textSelection(.enabled) }
                    if hub.issues.isEmpty { Text("Select a module to manage its process, settings and logs.").foregroundStyle(.secondary) }
                }
            }
        }
        .onAppear { if selection == nil { selection = hub.modules.first?.id } }
        .toolbar { Button("Reload modules", systemImage: "arrow.clockwise") { hub.reload() } }
    }
}

struct ModuleDetail: View {
    @ObservedObject var hub: Hub
    let module: Module
    private var draft: Binding<String> {
        Binding(get: { hub.moduleDrafts[module.id] ?? module.manifest.source },
                set: { hub.moduleDrafts[module.id] = $0 })
    }
    @State private var message = ""
    @State private var confirmFork = false

    var body: some View {
        Page(module.name) {
            HStack {
                Health(state: hub.states[module.id])
                Text(hub.states[module.id] ?? "Idle")
                Spacer()
                Text(module.source).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                ForEach(["install", "start", "stop", "restart", "status"], id: \.self) { action in
                    Button(action.capitalized) { hub.act(action, module: module) }
                        .disabled(isDisabled(action))
                }
            }
            if Hub.githubSlug(module.source) != nil {
                Button("Fork on GitHub…") { confirmFork = true }
                    .disabled(hub.busy.contains(module.id) || hub.states[module.id] == "Running" || hub.hasDraft(module))
                    .confirmationDialog("Fork \(module.name) using your authenticated GitHub account?", isPresented: $confirmFork) {
                        Button("Create fork and switch checkout") {
                            Task {
                                do { try await hub.fork(module); message = "Now using your fork." }
                                catch { message = error.localizedDescription }
                            }
                        }
                    }
            }
            SchemaView(hub: hub, module: module)
            DisclosureGroup("Edit module.toml") {
                TextEditor(text: draft).font(.system(.body, design: .monospaced)).frame(minHeight: 180)
                HStack {
                    Button("Save manifest") {
                        do { try hub.saveDraft(module); message = "Manifest saved." }
                        catch { message = error.localizedDescription }
                    }.disabled(hub.busy.contains(module.id) || hub.states[module.id] == "Running" || !hub.hasDraft(module))
                    Button("Reload manifest draft") {
                        hub.prepareDraft(module, force: true)
                        message = "Manifest loaded from disk."
                    }
                }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
            GroupBox("Process log") {
                ScrollView {
                    Text(hub.logs[module.id] ?? "No output yet.")
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 95, maxHeight: 210)
            }
        }
        .onAppear { hub.prepareDraft(module) }
    }

    private func isDisabled(_ action: String) -> Bool {
        if hub.busy.contains(module.id) { return true }
        let running = hub.states[module.id] == "Running"
        switch action {
        case "start": return running || module.command("start").isEmpty
        case "stop": return !running && module.command("stop").isEmpty
        case "restart": return module.command("start").isEmpty
        default: return module.command(action).isEmpty
        }
    }
}

struct SchemaView: View {
    @ObservedObject var hub: Hub
    let module: Module

    var body: some View {
        if !module.keys.isEmpty {
            GroupBox("Module settings") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(module.keys, id: \.self) { key in
                        SchemaField(hub: hub, module: module, key: key)
                            .id(key + (module.manifest.sections["settings." + key]?.description ?? ""))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
            }
        }
    }
}

struct SchemaField: View {
    @ObservedObject var hub: Hub
    let module: Module
    let key: String
    @State private var text = ""
    @State private var checked = false
    @State private var message = ""
    private var section: String { "settings." + key }
    private var label: String { module.manifest.read(String.self, "label", section: section) ?? key.replacingOccurrences(of: "_", with: " ").capitalized }
    private var type: String { module.manifest.read(String.self, "type", section: section) ?? "string" }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if type == "boolean" {
                Toggle(label, isOn: $checked).onChange(of: checked) { _, value in
                    let current = hub.value(module, key: key) ?? module.manifest.sections[section]?["default"] ?? "false"
                    if value != (current == "true") { save(literal: Manifest.literal(value)) }
                }
            } else {
                HStack {
                    TextField(label, text: $text).onSubmit(commit)
                    Button("Save", action: commit)
                }
            }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.red) }
        }.onAppear {
            let value = hub.value(module, key: key) ?? module.manifest.sections[section]?["default"] ?? ""
            checked = value == "true"
            if type == "string" { text = (try? JSONDecoder().decode(String.self, from: Data(value.utf8))) ?? "" }
            else { text = value }
        }
    }

    private func commit() {
        switch type {
        case "string": save(literal: Manifest.literal(text))
        case "integer":
            if let number = Int(text) { save(literal: Manifest.literal(number)) }
            else { message = "Enter a whole number." }
        case "number":
            if let number = Double(text), number.isFinite { save(literal: Manifest.literal(number)) }
            else { message = "Enter a finite number." }
        default: message = "Unsupported type: " + type
        }
    }

    private func save(literal: String) {
        do { try hub.set(module, key: key, literal: literal); message = "" }
        catch { message = error.localizedDescription }
    }
}

struct AddModuleView: View {
    @ObservedObject var hub: Hub
    @State private var id = ""
    @State private var input = ""
    @State private var cask = false
    @State private var waiting = false
    @State private var message = ""

    var body: some View {
        Page("Add module") {
            TextField("Homebrew name or GitHub HTTPS URL", text: $input)
                .textFieldStyle(.roundedBorder)
            TextField("Module ID", text: $id).textFieldStyle(.roundedBorder)
            Toggle("Homebrew cask", isOn: $cask).disabled(Hub.githubSlug(input) != nil)
            Text("Install runs the selected Homebrew package or clones the GitHub repo. Review its source before adding start commands.").foregroundStyle(.secondary)
            HStack {
                Button("Create and install") {
                    waiting = true
                    Task {
                        defer { waiting = false }
                        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
                        let name = id.isEmpty ? (Hub.githubSlug(source) ?? source).split(separator: "/").last.map(String.init)?.lowercased() ?? "" : id
                        do { try await hub.add(id: name, input: source, cask: cask); message = "Module added. Edit its commands and schema in Modules." }
                        catch { message = error.localizedDescription }
                    }
                }.buttonStyle(.borderedProminent).disabled(waiting || input.isEmpty)
                if waiting { ProgressView().controlSize(.small) }
            }
            if !message.isEmpty { Text(message).textSelection(.enabled) }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var hub: Hub
    @State private var message = ""

    var body: some View {
        Page("Settings") {
            LabeledContent("Status endpoint", value: hub.endpoint)
            LabeledContent("Notifications", value: "Off")
            Text(hub.configURL.path).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            TextEditor(text: $hub.themeText)
                .font(.system(.body, design: .monospaced)).frame(minHeight: 260).border(.quaternary)
            HStack {
                Button("Save settings") { update { try hub.saveTheme() } }.buttonStyle(.borderedProminent)
                Button("Reload from disk") { update { try hub.loadTheme(); hub.hud.configureHotKey(enabled: hub.theme.hotkey); hub.hud.place() } }
            }
            if let notice = hub.notices["Settings"] { Text(notice).foregroundStyle(.secondary) }
            if !message.isEmpty { Text(message).textSelection(.enabled) }
        }
    }

    private func update(_ action: () throws -> Void) {
        do { try action(); message = "Settings loaded." }
        catch { message = error.localizedDescription }
    }
}
