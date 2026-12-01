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
    @Published var error = ""

    private let events = EKEventStore()
    private weak var brain: BrainModel?
    private var observer: NSObjectProtocol?
    private var poll: Task<Void,Never>?
    private var loadingNotes = false
    private var notesNeedsRefresh = false

    func bind(_ brain: BrainModel) {
        guard self.brain == nil else { return }
        self.brain = brain
        reminderSelection = selections("reminder")
        noteSelection = selections("note")
        if EKEventStore.authorizationStatus(for:.reminder) == .fullAccess {
            setupReminderObserver()
            refreshReminders()
        }
        if !noteSelection.isEmpty { startNotePoll() }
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
                    try purge(kind:kind,container:id,keep:[],db:db)
                }
                brain?.tick(force:true)
            }
            if kind == "note" {
                noteSelection = selections(kind)
                notes.removeAll { !noteSelection.contains($0.container) }
                startNotePoll()
                Task { await refreshNotes() }
            } else {
                reminderSelection = selections(kind)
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
        let lists = iCloudCalendars
        reminderLists = lists.map { PersonalFolder(id:$0.calendarIdentifier,title:$0.title) }
        let filtered = lists.filter { reminderSelection.contains($0.calendarIdentifier) }
        guard !filtered.isEmpty else { reminders = []; return }
        let predicate = events.predicateForReminders(in:filtered)
        events.fetchReminders(matching:predicate) { [weak self] items in
            Task { @MainActor in
                guard let self else { return }
                self.reminders = (items ?? []).filter { self.reminderSelection.contains($0.calendar.calendarIdentifier) }.map {
                    PersonalItem(id:$0.calendarItemIdentifier,container:$0.calendar.calendarIdentifier,title:$0.title ?? "",
                                 body:$0.notes ?? "",completed:$0.isCompleted)
                }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                if items != nil {
                    let valid = Set(filtered.map(\.calendarIdentifier)).intersection(self.reminderSelection)
                    self.sync(self.reminders,kind:"reminder",containers:valid)
                }
            }
        }
    }

    func saveReminder(_ item: PersonalItem?, list: String, title: String, body: String, completed: Bool) throws {
        guard reminderSelection.contains(list), let calendar = iCloudCalendars.first(where: { $0.calendarIdentifier == list }) else {
            throw HubError("Select an iCloud list before editing reminders.")
        }
        let reminder: EKReminder
        if let item {
            guard let existing = events.calendarItem(withIdentifier:item.id) as? EKReminder,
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
        refreshReminders()
    }

    func discoverNotes() {
        Task {
            do {
                let separator = "|CORVUS-" + UUID().uuidString + "|"
                let script = """
                on folderRows(f, sep)
                    tell application "Notes"
                        set rows to (id of f as text) & sep & (name of f as text) & sep
                        repeat with subfolder in (every folder of f)
                            set rows to rows & my folderRows(contents of subfolder, sep)
                        end repeat
                        return rows
                    end tell
                end folderRows
                tell application "Notes"
                    set rows to ""
                    repeat with f in (every folder of account "iCloud")
                        set rows to rows & my folderRows(contents of f, \(Self.quote(separator)))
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
        var queried = Set<String>()
        for id in noteSelection.sorted() {
            if Task.isCancelled { return }
            guard noteSelection.contains(id) else { continue }
            let separator = "|CORVUS-" + UUID().uuidString + "|"
            do {
                let raw = try await Self.script("""
                \(Self.folderResolver)
                tell application "Notes"
                    set f to my selectedFolder(\(Self.quote(id)))
                    set rows to ""
                    repeat with n in (every note of f)
                        set rows to rows & (id of n as text) & \(Self.quote(separator)) & (name of n as text) & \(Self.quote(separator)) & (body of n as text) & \(Self.quote(separator))
                    end repeat
                    return rows
                end tell
                """)
                queried.insert(id)
                let fields = raw.components(separatedBy:separator)
                for index in stride(from:0,to:max(0,fields.count-1),by:3) where index+2 < fields.count {
                    let html = fields[index+2]
                    result.append(PersonalItem(id:fields[index],container:id,title:fields[index+1],body:Self.markdown(html),
                                               completed:false,editable:html.range(of:#"<(?:img|object|attachment|table|video|audio)\b"#,options:[.regularExpression,.caseInsensitive]) == nil))
                }
            } catch { self.error = error.localizedDescription }
        }
        notes = result.filter { noteSelection.contains($0.container) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        sync(notes,kind:"note",containers:queried.intersection(noteSelection))
    }

    func saveNote(_ item: PersonalItem?, folder: String, title: String, body: String) async throws {
        guard noteSelection.contains(folder), item?.editable != false, item == nil || item?.container == folder else {
            throw HubError("Choose a selected Notes folder and a text-only note.")
        }
        let html = "<h1>" + Self.escapeHTML(title) + "</h1>" + Self.html(body)
        let command = item.map { "set body of (first note of f whose id is " + Self.quote($0.id) + ") to " + Self.quote(html) }
            ?? "make new note at f with properties {body:" + Self.quote(html) + "}"
        _ = try await Self.script("""
        \(Self.folderResolver)
        tell application "Notes"
            set f to my selectedFolder(\(Self.quote(folder)))
            \(command)
            return "OK"
        end tell
        """)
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
    @State private var selected = ""
    @State private var folder = ""
    @State private var title = ""
    @State private var bodyText = ""
    @State private var completed = false
    @State private var message = ""
    @State private var saving = false

    private var isNote: Bool { kind == "note" }
    private var folders: [PersonalFolder] { isNote ? sync.noteFolders : sync.reminderLists }
    private var enabled: Set<String> { isNote ? sync.noteSelection : sync.reminderSelection }
    private var items: [PersonalItem] { isNote ? sync.notes : sync.reminders }

    var body: some View {
        Page(isNote ? "Notes" : "Reminders") {
            Button(isNote ? "List iCloud Notes folders" : "Connect iCloud Reminders") {
                if isNote { sync.discoverNotes() } else { sync.authorizeReminders() }
            }
            ForEach(folders) { list in
                Toggle(list.title,isOn:Binding(get:{ enabled.contains(list.id) },set:{ sync.select(kind,id:list.id,value:$0) }))
            }
            if !enabled.isEmpty {
                Picker("Item",selection:$selected) {
                    Text("New item").tag("")
                    ForEach(items) { Text($0.title).tag($0.id) }
                }.onChange(of:selected) { _,id in
                    if let item = items.first(where:{ $0.id==id }) {
                        title=item.title; bodyText=item.body; completed=item.completed; folder=item.container
                    } else { title="";bodyText="";completed=false }
                }
                Picker(isNote ? "Folder" : "List",selection:$folder) {
                    Text("Choose").tag("")
                    ForEach(folders.filter { enabled.contains($0.id) }) { Text($0.title).tag($0.id) }
                }.disabled(!selected.isEmpty)
                TextField("Title",text:$title)
                TextEditor(text:$bodyText).frame(minHeight:120).border(.quaternary)
                if !isNote { Toggle("Completed",isOn:$completed) }
                let item = items.first(where:{ $0.id==selected })
                Button("Save") { save(item) }.disabled(title.isEmpty || !enabled.contains(folder) || item?.editable == false || saving)
                if let item {
                    let node = BrainNode(id:kind+":"+item.id,type:kind,agent:"icloud",raw_text:item.title+"\n\n"+item.body)
                    ExpressButtons(brain:brain,node:node)
                    if isNote, let reply=brain.expression(for:node.id) {
                        Button("Use latest idea as draft") { bodyText=reply }
                    }
                }
            }
            if !sync.error.isEmpty { Text(sync.error).textSelection(.enabled).foregroundStyle(.secondary) }
            if !message.isEmpty { Text(message).textSelection(.enabled) }
        }
    }

    private func save(_ item: PersonalItem?) {
        saving=true
        Task {
            defer { saving=false }
            do {
                if isNote { try await sync.saveNote(item,folder:folder,title:title,body:bodyText) }
                else { try sync.saveReminder(item,list:folder,title:title,body:bodyText,completed:completed) }
                message="Saved to iCloud."
            } catch { message=error.localizedDescription }
        }
    }
}
