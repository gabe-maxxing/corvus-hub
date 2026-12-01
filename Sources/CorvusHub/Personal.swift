import AppKit
import EventKit
import SwiftUI

struct PersonalItem: Identifiable {
    let id: String
    let container: String
    let title: String
    let body: String
    let completed: Bool
    var editable = true
}

struct PersonalFolder: Identifiable {
    let id: String
    let title: String
}

@MainActor
final class PersonalSync: ObservableObject {
    @Published var reminderLists: [PersonalFolder] = []
    @Published var noteFolders: [PersonalFolder] = []
    @Published var reminders: [PersonalItem] = []
    @Published var notes: [PersonalItem] = []
    @Published var reminderSelection = Set<String>()
    @Published var noteSelection = Set<String>()
    @Published private(set) var chosenNotes = Set<String>()
    @Published private(set) var chosenReminders = Set<String>()
    @Published private(set) var noteCatalog: [PersonalItem] = []
    @Published private(set) var reminderCatalog: [PersonalItem] = []
    @Published var error = ""

    private let events = EKEventStore()
    private weak var brain: BrainModel?
    private var observer: NSObjectProtocol?
    private var poll: Task<Void,Never>?
    private var loadingNotes = false
    private var notesNeedsRefresh = false
    private var reminderGeneration = 0

    func bind(_ brain: BrainModel) {
        guard self.brain == nil else { return }
        self.brain = brain
        migrateItemSelections()
        reminderSelection = selections("reminder")
        noteSelection = selections("note")
        if EKEventStore.authorizationStatus(for:.reminder) == .fullAccess {
            setupReminderObserver()
            refreshReminders()
        }
        if !noteSelection.isEmpty { startNotePoll() }
    }

    private func migrateItemSelections() {
        guard let db = brain?.store else { return }
        do {
            try Self.migrateItemSelections(in: db)
            chosenNotes = selections("note:item")
            chosenReminders = selections("reminder:item")
        } catch { self.error = error.localizedDescription }
    }

    static func migrateItemSelections(in db: BrainStore) throws {
        try db.transaction {
            let migrated = Set(try db.query("SELECT id FROM selections WHERE integration='personal:migration'").compactMap { $0["id"] })
            for kind in ["note", "reminder"] where !migrated.contains(kind) {
                let rows = try db.query("""
                    SELECT id FROM nodes WHERE type=? AND agent='icloud'
                    AND project IN (SELECT id FROM selections WHERE integration=?)
                    """, [kind, kind])
                for row in rows {
                    let prefix = kind + ":"
                    if let id = row["id"], id.hasPrefix(prefix) {
                        try db.run("INSERT OR IGNORE INTO selections VALUES(?,?)", [kind + ":item", String(id.dropFirst(prefix.count))])
                    }
                }
                try db.run("INSERT OR IGNORE INTO selections VALUES(?,?)", ["personal:migration", kind])
            }
        }
    }

    private func include(_ id: String, kind: String) throws {
        guard !id.isEmpty, let db = brain?.store else { throw HubError("Hub storage is unavailable.") }
        try db.run("INSERT OR IGNORE INTO selections VALUES(?,?)", [kind + ":item", id])
        if kind == "note" { chosenNotes.insert(id) } else { chosenReminders.insert(id) }
    }

    func applyItems(_ kind: String, container: String, ids: Set<String>) throws {
        guard let db = brain?.store else { throw HubError("Hub storage is unavailable.") }
        let sourceIDs = kind == "note" ? noteSelection : reminderSelection
        let catalog = kind == "note" ? noteCatalog : reminderCatalog
        guard sourceIDs.contains(container) else { throw HubError("Choose a source first.") }
        let visible = Set(catalog.filter { $0.container == container }.map(\.id))
        guard ids.isSubset(of: visible) else { throw HubError("The item list changed. Refresh your selection.") }
        try Self.writeItemSelection(in: db, kind: kind, visible: visible, selected: ids)
        if kind == "note" {
            chosenNotes = selections("note:item")
            notes.removeAll { !chosenNotes.contains($0.id) }
            Task { await refreshNotes() }
        } else {
            chosenReminders = selections("reminder:item")
            reminders.removeAll { !chosenReminders.contains($0.id) }
            refreshReminders()
        }
        brain?.tick(force: true)
    }

    static func writeItemSelection(in db: BrainStore, kind: String, visible: Set<String>, selected: Set<String>) throws {
        guard ["note", "reminder"].contains(kind), selected.isSubset(of: visible) else {
            throw HubError("The item list changed. Refresh your selection.")
        }
        let integration = kind + ":item"
        try db.transaction {
            let previous = Set(try db.query("SELECT id FROM selections WHERE integration=?", [integration]).compactMap { $0["id"] })
                .intersection(visible)
            for id in selected.subtracting(previous) {
                try db.run("INSERT OR IGNORE INTO selections VALUES(?,?)", [integration, id])
            }
            for id in previous.subtracting(selected) {
                try db.run("DELETE FROM selections WHERE integration=? AND id=?", [integration, id])
                let node = kind + ":" + id
                try db.run("DELETE FROM edges WHERE source=? OR target=?", [node, node])
                try db.run("DELETE FROM nodes WHERE id=?", [node])
            }
        }
    }

    private func selections(_ kind: String) -> Set<String> {
        Set((try? brain?.store?.query("SELECT id FROM selections WHERE integration=?",[kind]).compactMap { $0["id"] }) ?? [])
    }

    func select(_ kind: String, id: String, value: Bool) {
        guard let db=brain?.store else { return }
        do {
            if value { try db.run("INSERT OR IGNORE INTO selections VALUES(?,?)",[kind,id]) }
            else {
                try db.transaction {
                    try db.run("DELETE FROM selections WHERE integration=? AND id=?",[kind,id])
                    let prefix = kind + ":"
                    let catalog = kind == "note" ? noteCatalog : reminderCatalog
                    var itemIDs = Set(catalog.filter { $0.container == id }.map(\.id))
                    for row in try db.query("SELECT id FROM nodes WHERE type=? AND project=?", [kind, id]) {
                        if let node = row["id"], node.hasPrefix(prefix) { itemIDs.insert(String(node.dropFirst(prefix.count))) }
                    }
                    for item in itemIDs {
                        try db.run("DELETE FROM selections WHERE integration=? AND id=?", [kind + ":item", item])
                    }
                    try purge(kind:kind,container:id,keep:[],db:db)
                }
                brain?.tick(force:true)
            }
            if kind == "note" {
                noteSelection = selections(kind)
                chosenNotes = selections("note:item")
                noteCatalog.removeAll { !noteSelection.contains($0.container) }
                notes.removeAll { !noteSelection.contains($0.container) }
                startNotePoll()
                Task { await refreshNotes() }
            } else {
                reminderSelection = selections(kind)
                chosenReminders = selections("reminder:item")
                reminderCatalog.removeAll { !reminderSelection.contains($0.container) }
                reminders.removeAll { !reminderSelection.contains($0.container) }
                refreshReminders()
            }
        } catch { self.error = error.localizedDescription }
    }

    private var iCloudCalendars: [EKCalendar] {
        events.calendars(for:.reminder).filter { $0.source.sourceType == .calDAV && $0.source.title == "iCloud" }
    }

    func authorizeReminders() {
        Task {
            do {
                guard try await events.requestFullAccessToReminders() else { throw HubError("Reminders access was declined.") }
                setupReminderObserver()
                refreshReminders()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func setupReminderObserver() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName:.EKEventStoreChanged,object:events,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.refreshReminders() }
        }
    }

    func refreshReminders() {
        reminderGeneration += 1
        let generation = reminderGeneration
        let lists = iCloudCalendars
        reminderLists = lists.map { PersonalFolder(id:$0.calendarIdentifier,title:$0.title) }
        let filtered = lists.filter { reminderSelection.contains($0.calendarIdentifier) }
        guard !filtered.isEmpty else { reminders = []; reminderCatalog = []; return }
        let predicate = events.predicateForReminders(in:filtered)
        events.fetchReminders(matching:predicate) { [weak self] items in
            Task { @MainActor in
                guard let self, self.reminderGeneration == generation, let items else { return }
                let results = items.filter { self.reminderSelection.contains($0.calendar.calendarIdentifier) }
                    .sorted { ($0.title ?? "").localizedStandardCompare($1.title ?? "") == .orderedAscending }
                self.reminderCatalog = results.map {
                    PersonalItem(id:$0.calendarItemIdentifier, container:$0.calendar.calendarIdentifier, title:$0.title ?? "",
                                 body:"", completed:$0.isCompleted)
                }
                self.reminders = results.filter { self.chosenReminders.contains($0.calendarItemIdentifier) }.map {
                    PersonalItem(id:$0.calendarItemIdentifier, container:$0.calendar.calendarIdentifier, title:$0.title ?? "",
                                 body:$0.notes ?? "", completed:$0.isCompleted)
                }
                let valid = Set(filtered.map(\.calendarIdentifier)).intersection(self.reminderSelection)
                self.sync(self.reminders,kind:"reminder",containers:valid)
            }
        }
    }

    func saveReminder(_ item: PersonalItem?, list: String, title: String, body: String, completed: Bool) throws {
        guard reminderSelection.contains(list), let calendar = iCloudCalendars.first(where: { $0.calendarIdentifier == list }) else {
            throw HubError("Select an iCloud list before editing reminders.")
        }
        let reminder: EKReminder
        if let item {
            guard chosenReminders.contains(item.id), let existing = events.calendarItem(withIdentifier:item.id) as? EKReminder,
                  existing.calendar.calendarIdentifier == list else { throw HubError("Reminder no longer belongs to the selected list.") }
            reminder = existing
        } else {
            reminder = EKReminder(eventStore:events)
            reminder.calendar = calendar
        }
        reminder.title = title
        reminder.notes = body
        reminder.isCompleted = completed
        try events.save(reminder,commit:true)
        if item == nil { try include(reminder.calendarItemIdentifier, kind: "reminder") }
        refreshReminders()
    }

    func discoverNotes() {
        Task {
            do {
                let separator = "|CORVUS-" + UUID().uuidString + "|"
                let script = """
                on folderRows(f, sep, parentPath)
                    tell application "Notes"
                        set folderPath to parentPath & (name of f as text)
                        set rows to (id of f as text) & sep & folderPath & sep
                        repeat with subfolder in (every folder of f)
                            set rows to rows & my folderRows(contents of subfolder, sep, folderPath & " / ")
                        end repeat
                        return rows
                    end tell
                end folderRows
                tell application "Notes"
                    set rows to ""
                    repeat with f in (every folder of account "iCloud")
                        set rows to rows & my folderRows(contents of f, \(Self.quote(separator)), "")
                    end repeat
                    return rows
                end tell
                """
                let raw = try await Self.script(script)
                let bits = raw.components(separatedBy:separator)
                noteFolders = stride(from:0,to:max(0,bits.count-1),by:2).compactMap { index -> PersonalFolder? in
                    guard index+1 < bits.count, !bits[index].isEmpty else { return nil }
                    return PersonalFolder(id:bits[index],title:bits[index+1])
                }.reduce(into:[PersonalFolder]()) { rows, folder in
                    if !rows.contains(where:{ $0.id == folder.id }) { rows.append(folder) }
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func startNotePoll() {
        if noteSelection.isEmpty { poll?.cancel(); poll = nil; return }
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshNotes()
                try? await Task.sleep(for:.seconds(30))
            }
        }
    }

    private func refreshNotes() async {
        if loadingNotes { notesNeedsRefresh = true; return }
        guard !noteSelection.isEmpty else { notes = []; return }
        loadingNotes = true
        defer {
            loadingNotes = false
            if notesNeedsRefresh {
                notesNeedsRefresh = false
                Task { await refreshNotes() }
            }
        }
        var result: [PersonalItem] = []
        var catalog: [PersonalItem] = []
        var queried = Set<String>()
        for id in noteSelection.sorted() {
            if Task.isCancelled { return }
            guard noteSelection.contains(id) else { continue }
            let separator = "|CORVUS-" + UUID().uuidString + "|"
            do {
                let requested = chosenNotes
                let selected = requested.sorted().map(Self.quote).joined(separator: ", ")
                let raw = try await Self.script("""
                \(Self.folderResolver)
                tell application "Notes"
                    set includedIDs to {\(selected)}
                    set f to my selectedFolder(\(Self.quote(id)))
                    set rows to \(Self.quote(separator))
                    repeat with n in (every note of f)
                        set noteID to (id of n as text)
                        set noteBody to ""
                        if includedIDs contains noteID then set noteBody to (body of n as text)
                        set rows to rows & noteID & \(Self.quote(separator)) & (name of n as text) & \(Self.quote(separator)) & noteBody & \(Self.quote(separator))
                    end repeat
                    return rows
                end tell
                """)
                guard requested == chosenNotes, noteSelection.contains(id) else {
                    notesNeedsRefresh = true
                    continue
                }
                let fields = Array(raw.components(separatedBy:separator).dropFirst())
                guard raw.hasPrefix(separator), fields.last?.trimmingCharacters(in: .whitespacesAndNewlines) == "",
                      (fields.count - 1).isMultiple(of: 3) else {
                    self.error = "Notes returned an incomplete folder. Try a smaller folder."
                    continue
                }
                queried.insert(id)
                for index in stride(from:0,to:max(0,fields.count-1),by:3) where index+2 < fields.count {
                    catalog.append(PersonalItem(id:fields[index], container:id, title:fields[index+1], body:"", completed:false))
                    guard chosenNotes.contains(fields[index]), noteSelection.contains(id) else { continue }
                    let html = fields[index+2]
                    result.append(PersonalItem(id:fields[index],container:id,title:fields[index+1],body:Self.markdown(html),
                                               completed:false,editable:html.range(of:#"<(?:img|object|attachment|table|video|audio)\b"#,options:[.regularExpression,.caseInsensitive]) == nil))
                }
            } catch { self.error = error.localizedDescription }
        }
        noteCatalog = (noteCatalog.filter { !queried.contains($0.container) } + catalog)
            .filter { noteSelection.contains($0.container) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        notes = (notes.filter { !queried.contains($0.container) } + result)
            .filter { noteSelection.contains($0.container) && chosenNotes.contains($0.id) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        sync(notes,kind:"note",containers:queried.intersection(noteSelection))
    }

    func saveNote(_ item: PersonalItem?, folder: String, title: String, body: String) async throws {
        guard noteSelection.contains(folder), item?.editable != false, item == nil || (item?.container == folder && item.map { chosenNotes.contains($0.id) } == true) else {
            throw HubError("Choose a selected Notes folder and a text-only note.")
        }
        let html = "<h1>" + Self.escapeHTML(title) + "</h1>" + Self.html(body)
        let command = item.map { "set body of (first note of f whose id is " + Self.quote($0.id) + ") to " + Self.quote(html) }
            ?? "set createdNote to make new note at f with properties {body:" + Self.quote(html) + "}\nreturn id of createdNote as text"
        let response = try await Self.script("""
        \(Self.folderResolver)
        tell application "Notes"
            set f to my selectedFolder(\(Self.quote(folder)))
            \(command)
            return "OK"
        end tell
        """)
        if item == nil, noteSelection.contains(folder) {
            try include(response.trimmingCharacters(in: .whitespacesAndNewlines), kind: "note")
        }
        await refreshNotes()
    }

    private func purge(kind:String,container:String,keep:Set<String>,db:BrainStore) throws {
        for row in try db.query("SELECT id FROM nodes WHERE type=? AND project=?",[kind,container]) {
            if let id=row["id"],!keep.contains(id) {
                try db.run("DELETE FROM edges WHERE source=? OR target=?",[id,id])
                try db.run("DELETE FROM nodes WHERE id=?",[id])
            }
        }
    }

    private func sync(_ items: [PersonalItem],kind: String,containers:Set<String>) {
        guard let db = brain?.store else { return }
        do {
            try db.transaction {
                for container in containers {
                    try purge(kind:kind,container:container,
                              keep:Set(items.filter { $0.container==container }.map { kind+":"+$0.id }),db:db)
                }
                for item in items where containers.contains(item.container) {
                    let body = item.title + (item.body.isEmpty ? "" : "\n\n"+item.body)
                    try db.put(BrainNode(id:kind+":"+item.id,type:kind,agent:"icloud",status:item.completed ? "completed" : "ready",
                                         raw_text:body,project:item.container))
                }
            }
            brain?.tick(force:true)
        } catch { self.error = error.localizedDescription }
    }

    private static let folderResolver = """
    on findFolder(f, wanted)
        tell application "Notes"
            if (id of f as text) is wanted then return f
            repeat with subfolder in (every folder of f)
                set foundFolder to my findFolder(contents of subfolder, wanted)
                if foundFolder is not missing value then return foundFolder
            end repeat
            return missing value
        end tell
    end findFolder
    on selectedFolder(wanted)
        tell application "Notes"
            repeat with f in (every folder of account "iCloud")
                set foundFolder to my findFolder(contents of f, wanted)
                if foundFolder is not missing value then return foundFolder
            end repeat
            error "Selected folder is not in iCloud Notes"
        end tell
    end selectedFolder
    """

    private static func script(_ source: String) async throws -> String {
        try await Commands.run(["/usr/bin/osascript","-"],timeout:35,input:source,byteLimit:1_000_000)
    }

    private static func quote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
            .replacingOccurrences(of:"\r",with:"\\r").replacingOccurrences(of:"\n",with:"\\n") + "\""
    }

    private static func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
    }

    private static func html(_ value: String) -> String {
        value.components(separatedBy:"\n").map { line in
            if line.hasPrefix("### ") { return "<h3>"+escapeHTML(String(line.dropFirst(4)))+"</h3>" }
            if line.hasPrefix("## ") { return "<h2>"+escapeHTML(String(line.dropFirst(3)))+"</h2>" }
            if line.hasPrefix("# ") { return "<h2>"+escapeHTML(String(line.dropFirst(2)))+"</h2>" }
            return "<div>"+escapeHTML(line)+"</div>"
        }.joined()
    }

    private static func markdown(_ value: String) -> String {
        var html = value
        html = html.replacingOccurrences(of:#"(?is)^\s*<h1[^>]*>.*?</h1>"#,with:"",options:.regularExpression)
        for level in 1...3 {
            html = html.replacingOccurrences(of:"(?i)<h\(level)[^>]*>",with:"\n"+String(repeating:"#",count:level)+" ",options:.regularExpression)
        }
        html = html.replacingOccurrences(of:#"(?i)</(?:div|p|h[1-6]|li)>|<br\s*/?>"#,with:"\n",options:.regularExpression)
        html = html.replacingOccurrences(of:#"<[^>]*>"#,with:"",options:.regularExpression)
        for (encoded, literal) in [("&nbsp;"," "),("&lt;","<"),("&gt;",">"),("&quot;","\""),("&#39;","'"),("&amp;","&")] {
            html = html.replacingOccurrences(of:encoded,with:literal)
        }
        return html.trimmingCharacters(in:.whitespacesAndNewlines)
    }
}

struct PersonalView: View {
    @ObservedObject var sync: PersonalSync
    @ObservedObject var brain: BrainModel
    let kind: String
    @State private var source = ""
    @State private var query = ""
    @State private var workingSelection: Set<String>?
    @State private var editor: EditorDraft?
    @State private var message = ""

    private var isNote: Bool { kind == "note" }
    private var singular: String { isNote ? "note" : "reminder" }
    private var sourceLabel: String { isNote ? "Folder" : "List" }
    private var folders: [PersonalFolder] { isNote ? sync.noteFolders : sync.reminderLists }
    private var enabled: Set<String> { isNote ? sync.noteSelection : sync.reminderSelection }
    private var imported: Set<String> { isNote ? sync.chosenNotes : sync.chosenReminders }
    private var items: [PersonalItem] { isNote ? sync.notes : sync.reminders }
    private var catalog: [PersonalItem] { isNote ? sync.noteCatalog : sync.reminderCatalog }
    private var visible: [PersonalItem] { catalog.filter { $0.container == source } }
    private var selectedHere: Set<String> { imported.intersection(visible.map(\.id)) }
    private var sourceReady: Bool { !source.isEmpty && enabled.contains(source) && folders.contains { $0.id == source } }

    var body: some View {
        Page(isNote ? "Notes" : "Reminders") {
            HStack {
                Button(isNote ? "Find iCloud folders" : "Find iCloud lists") {
                    message = ""
                    if isNote { sync.discoverNotes() } else { sync.authorizeReminders() }
                }
                Button("New " + singular) {
                    if folders.isEmpty {
                        if isNote { sync.discoverNotes() } else { sync.authorizeReminders() }
                    }
                    editor = EditorDraft(item: nil, container: source)
                }.buttonStyle(.borderedProminent)
            }
            Picker(sourceLabel, selection: $source) {
                Text("Choose an iCloud " + sourceLabel.lowercased()).tag("")
                ForEach(folders) { Text($0.title).tag($0.id) }
            }
            .onChange(of: source) { _, value in
                workingSelection = nil
                query = ""
                message = ""
                if !value.isEmpty && !enabled.contains(value) { sync.select(kind, id: value, value: true) }
            }

            if sourceReady {
                if let draft = workingSelection {
                    selectionView(draft)
                } else {
                    HStack {
                        Text("\(selectedHere.count) selected in Hub").font(.headline)
                        Spacer()
                        Button("Choose what to import…") { workingSelection = imported }
                    }
                    if selectedHere.isEmpty {
                        Text("Choose individual items from this " + sourceLabel.lowercased() + " to bring into Hub.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(items.filter { $0.container == source }) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(item.title.isEmpty ? "Untitled" : item.title).font(.headline)
                                if item.completed { Image(systemName: "checkmark.circle.fill").help("Completed") }
                                Spacer()
                                Button(item.editable ? "Edit" : "View") { editor = EditorDraft(item: item, container: item.container) }
                            }
                            if !item.body.isEmpty { Text(item.body).lineLimit(2).foregroundStyle(.secondary) }
                            let node = BrainNode(id: kind + ":" + item.id, type: kind, agent: "icloud",
                                                 raw_text: item.title + "\n\n" + item.body)
                            ExpressButtons(brain: brain, node: node)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            } else {
                Text("Find your iCloud sources, then choose the " + sourceLabel.lowercased() + " you want to browse.")
                    .foregroundStyle(.secondary)
            }
            if !sync.error.isEmpty { Text(sync.error).textSelection(.enabled).foregroundStyle(.secondary) }
            if !message.isEmpty { Text(message).textSelection(.enabled) }
        }
        .sheet(item: $editor) { draft in
            PersonalEditor(sync: sync, brain: brain, isNote: isNote, draft: draft) { destination in
                source = destination
                message = "Saved to iCloud."
            }
        }
    }

    private func selectionView(_ draft: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pick individual " + (isNote ? "notes" : "reminders")).font(.headline)
            Text("Hub shows titles here. Only checked items sync after you apply.")
                .foregroundStyle(.secondary)
            TextField("Search titles", text: $query).textFieldStyle(.roundedBorder)
            let matches = visible.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(matches) { item in
                    Toggle(item.title.isEmpty ? "Untitled" : item.title, isOn: Binding {
                        workingSelection?.contains(item.id) ?? false
                    } set: { value in
                        if value { workingSelection?.insert(item.id) } else { workingSelection?.remove(item.id) }
                    })
                }
            }
            if matches.isEmpty { Text("No matching titles yet.").foregroundStyle(.secondary) }
            HStack {
                Text("\(draft.intersection(visible.map(\.id)).count) checked").foregroundStyle(.secondary)
                Spacer()
                Button("Clear checks") { workingSelection?.subtract(visible.map(\.id)) }
                    .disabled(draft.isDisjoint(with: visible.map(\.id)))
                Button("Cancel") { workingSelection = nil }
                Button("Apply selection") {
                    do {
                        try sync.applyItems(kind, container: source, ids: draft.intersection(visible.map(\.id)))
                        workingSelection = nil
                        message = "Selection saved. Unchecked items are removed from Hub only."
                    } catch { message = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }
    }

    struct EditorDraft: Identifiable {
        let id = UUID()
        let item: PersonalItem?
        let container: String
    }
}

private struct PersonalEditor: View {
    @ObservedObject var sync: PersonalSync
    @ObservedObject var brain: BrainModel
    @Environment(\.dismiss) private var dismiss
    let isNote: Bool
    let draft: PersonalView.EditorDraft
    let onSave: (String) -> Void
    @State private var folder: String
    @State private var title: String
    @State private var bodyText: String
    @State private var completed: Bool
    @State private var saving = false
    @State private var message = ""

    private var folders: [PersonalFolder] { isNote ? sync.noteFolders : sync.reminderLists }

    init(sync: PersonalSync, brain: BrainModel, isNote: Bool,
         draft: PersonalView.EditorDraft, onSave: @escaping (String) -> Void) {
        self.sync = sync
        self.brain = brain
        self.isNote = isNote
        self.draft = draft
        self.onSave = onSave
        _folder = State(initialValue: draft.container)
        _title = State(initialValue: draft.item?.title ?? "")
        _bodyText = State(initialValue: draft.item?.body ?? "")
        _completed = State(initialValue: draft.item?.completed ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text((draft.item == nil ? "New " : "Edit ") + (isNote ? "note" : "reminder")).font(.title2.bold())
            Picker(isNote ? "iCloud folder" : "iCloud list", selection: $folder) {
                Text("Choose a destination").tag("")
                ForEach(folders) { Text($0.title).tag($0.id) }
            }.disabled(draft.item != nil || saving)
            if folders.isEmpty {
                Text("Allow access to load your iCloud destinations.").foregroundStyle(.secondary)
                if !sync.error.isEmpty { Text(sync.error).foregroundStyle(.red) }
            }
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            TextEditor(text: $bodyText).frame(minHeight: 140).border(.quaternary)
                .accessibilityLabel("Body")
            if !isNote { Toggle("Completed", isOn: $completed) }
            if isNote, let item = draft.item, item.editable, let reply = brain.expression(for: "note:" + item.id) {
                Button("Use latest idea as draft") { bodyText = reply }
            }
            if draft.item?.editable == false {
                Text("Open Apple Notes to edit attachments and rich content.").foregroundStyle(.secondary)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Cancel") { dismiss() }.disabled(saving)
                Spacer()
                Button(draft.item == nil ? "Create in iCloud" : "Save to iCloud") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(saving || folder.isEmpty || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.item?.editable == false)
            }
        }.padding(24).frame(width: 520).interactiveDismissDisabled(saving)
    }

    private func save() {
        saving = true
        let destination = folder
        Task {
            defer { saving = false }
            do {
                let kind = isNote ? "note" : "reminder"
                if draft.item == nil && !(isNote ? sync.noteSelection : sync.reminderSelection).contains(destination) {
                    sync.select(kind, id: destination, value: true)
                }
                let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if isNote { try await sync.saveNote(draft.item, folder: destination, title: cleanTitle, body: bodyText) }
                else { try sync.saveReminder(draft.item, list: destination, title: cleanTitle, body: bodyText, completed: completed) }
                onSave(destination)
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }
}
