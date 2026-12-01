import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct FolderDrag: Codable {
    let member: String
    let origin: String?
    var text:String { "corvus-folder:"+Manifest.literal(self) }
    static func parse(_ raw:String) -> Self? {
        guard raw.hasPrefix("corvus-folder:"),raw.utf8.count<=4096 else { return nil }
        return try? JSONDecoder().decode(Self.self,from:Data(raw.dropFirst(14).utf8))
    }
}

struct FolderSidebar: View {
    @ObservedObject var shelf:CollectionShelf
    @Binding var expanded: Bool
    var body: some View {
        let nested=Set(shelf.folders.flatMap(\.members).filter {$0.hasPrefix("folder:")})
        let roots=shelf.folders.filter { !nested.contains($0.reference) && !shelf.style($0.reference).hidden }
            .sorted { ordering($0,$1) }
        DisclosureGroup("Collections", isExpanded: $expanded) {
            ForEach(roots) { folder in FolderBranch(shelf:shelf,folder:folder) }
            Button("Remove from folder") {}.buttonStyle(.plain).foregroundStyle(.secondary)
                .dropDestination(for:String.self) { sources,_ in
                    var accepted=false
                    for source in sources {
                        if let drop=FolderDrag.parse(source),let origin=drop.origin {
                            shelf.remove(drop.member,from:origin);accepted=true
                        }
                    }
                    return accepted
                }
                .help("Drop a member here to remove its membership.")
        }
    }

    private func ordering(_ left:HubFolder,_ right:HubFolder) -> Bool {
        let l=shelf.style(left.reference),r=shelf.style(right.reference)
        if l.pinned != r.pinned { return l.pinned }
        if l.order != r.order { return l.order<r.order }
        return left.name.localizedStandardCompare(right.name) == .orderedAscending
    }
}

private struct FolderBranch: View {
    @ObservedObject var shelf:CollectionShelf
    let folder:HubFolder
    let parent:String?
    @State private var expanded=false

    init(shelf:CollectionShelf,folder:HubFolder,parent:String?=nil) { self.shelf=shelf;self.folder=folder;self.parent=parent }

    var body: some View {
        let style=shelf.style(folder.reference)
        DisclosureGroup(isExpanded:$expanded) {
            ForEach(folder.members.filter {!shelf.style($0).hidden},id:\.self) { reference in
                if let child=shelf.folders.first(where:{$0.reference==reference}) {
                    FolderBranch(shelf:shelf,folder:child,parent:folder.id)
                } else {
                    let item=shelf.item(reference,catalog:shelf.catalog())
                    Button { shelf.open(reference) } label: {
                        StyledCollectionLabel(item:item,style:shelf.style(reference))
                    }.buttonStyle(.plain).draggable(FolderDrag(member:reference,origin:folder.id).text)
                }
            }
        } label: {
            Button { shelf.open(folder.reference) } label: {
                StyledCollectionLabel(item:shelf.item(folder.reference,catalog:shelf.catalog()),style:style)
            }.buttonStyle(.plain).draggable(FolderDrag(member:folder.reference,origin:parent).text)
        }
        .dropDestination(for:String.self) { sources,_ in
            let members=sources.compactMap(FolderDrag.parse)
            members.forEach { shelf.add($0.member,to:folder.id) }
            return !members.isEmpty
        }
    }
}

struct StyledCollectionLabel: View {
    let item:CollectionItem
    let style:ItemStyle
    var body: some View {
        let tint=SpriteFiles.hex(style.color).map { Color(nsColor:$0) } ?? .primary
        let end=SpriteFiles.hex(style.gradient).map {Color(nsColor:$0)} ?? tint
        HStack {
            CollectionIcon(code:style.icon,fallback:item.icon,size:CGFloat(style.size))
            Text(item.name).lineLimit(1)
            if style.pinned { Image(systemName:"pin.fill").font(.caption2) }
        }.font(style.font.isEmpty ? .system(size:CGFloat(style.size)):.custom(style.font,size:Double(style.size))).foregroundStyle(LinearGradient(colors:[tint,end],startPoint:.leading,endPoint:.trailing))
            .help(style.detail.isEmpty ? item.name : style.detail)
    }
}

struct CollectionPage: View {
    @ObservedObject var hub:Hub
    @ObservedObject var shelf:CollectionShelf
    @State private var title=""
    @State private var member=""
    @State private var customize=""
    @State private var styleItem:String?
    @State private var snapshots:[String]=[]
    @State private var chosenSnapshot=""
    @State private var restoreConfirm=false
    @State private var exporting=false
    @State private var exported:URL?
    @State private var publishConfirm=false

    var body: some View {
        Page("Folders and bundles") {
            HStack {
                TextField("New folder name",text:$title).textFieldStyle(.roundedBorder)
                Button("New folder") { shelf.create(title);title="" }.disabled(title.isEmpty)
                Button("New bundle") { shelf.create(title,bundle:true);title="" }.disabled(title.isEmpty)
                Button("Demo: Desk") { shelf.desk() }
            }
            Picker("Folder",selection:$shelf.selection) {
                Text("Choose a folder").tag(String?.none)
                ForEach(shelf.folders) { Text(shelf.item($0.reference,catalog:shelf.catalog()).name).tag(Optional($0.id)) }
            }
            if let folder=shelf.folders.first(where:{$0.id==shelf.selection}) { folderContents(folder) }
            Divider()
            HStack {
                Picker("Customize any item",selection:$customize) {
                    Text("Choose").tag("")
                    ForEach(shelf.catalog()) { Text($0.name+" · "+String($0.id.split(separator:":").first ?? "")).tag($0.id) }
                }
                Button("Customize…") { styleItem=customize }.disabled(customize.isEmpty)
            }
            HStack {
                Button("Import theme…") { importTheme() }
                Button("Export theme…") { exportTheme() }
                Button("Sprite editor") { hub.requestPage(.sprites) }
            }
            HStack {
                Button("Save Git snapshot") { shelf.saveSnapshot() }.disabled(shelf.snapshotBusy)
                Button("Refresh history") { refreshHistory() }
                Picker("Snapshot",selection:$chosenSnapshot) {
                    Text("Choose").tag("")
                    ForEach(snapshots,id:\.self) { Text($0).tag(String($0.split(separator:" ").first ?? "")) }
                }
                Button("Restore…") { restoreConfirm=true }.disabled(chosenSnapshot.isEmpty || shelf.snapshotBusy)
            }
            if !shelf.message.isEmpty { Text(shelf.message).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .sheet(isPresented:Binding(get:{styleItem != nil},set:{if !$0 {styleItem=nil}})) {
            if let styleItem { StyleEditor(shelf:shelf,reference:styleItem).id(styleItem) }
        }
        .confirmationDialog("Restore folders, theme and saved sprite files from this local commit?",isPresented:$restoreConfirm) {
            Button("Restore snapshot") { shelf.restoreSnapshot(chosenSnapshot) }
        }
        .confirmationDialog("Publish the exported bundle as a new public repository on your GitHub account?",isPresented:$publishConfirm) {
            Button("Publish public bundle") { publishBundle() }
        }
        .onChange(of:shelf.selection) { _,_ in exported=nil }
        .task { refreshHistory() }
    }

    private func folderContents(_ folder:HubFolder) -> some View {
        let catalog=shelf.catalog()
        let style=shelf.folderStyle(folder.id)
        let accent=SpriteFiles.hex(style.accent).map { Color(nsColor:$0) } ?? .accentColor
        let start=SpriteFiles.hex(style.background).map { Color(nsColor:$0) } ?? .clear
        let end=SpriteFiles.hex(style.gradient).map { Color(nsColor:$0) } ?? start
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                StyledCollectionLabel(item:shelf.item(folder.reference,catalog:catalog),style:style)
                Spacer()
                Button("Customize…") { styleItem=folder.reference }
                Button("New subfolder") { shelf.create(title,inside:folder.id);title="" }.disabled(title.isEmpty)
                Button("Open in graph") { hub.brain.graphSelection="collection:"+folder.id;hub.requestPage(.graph) }
            }
            Toggle("Bundle",isOn:Binding(get:{folder.bundle},set:{ value in shelf.update(folder.id){$0.bundle=value} }))
            Toggle("Show in menu bar",isOn:Binding(get:{folder.menuBar},set:{ value in shelf.update(folder.id){$0.menuBar=value} }))
            HStack {
                Picker("Add item",selection:$member) {
                    Text("Choose").tag("")
                    ForEach(catalog.filter {$0.id != folder.reference && !folder.members.contains($0.id)}) { item in
                        Text(item.name+" · "+String(item.id.split(separator:":").first ?? "")).tag(item.id)
                    }
                }
                Button("Add or tag") { shelf.add(member,to:folder.id);member="" }.disabled(member.isEmpty)
            }
            ForEach(folder.members.sorted { left,right in
                let l=shelf.style(left),r=shelf.style(right)
                return l.pinned != r.pinned ? l.pinned : l.order < r.order
            },id:\.self) { reference in
                HStack {
                    Button { shelf.open(reference) } label: {
                        StyledCollectionLabel(item:shelf.item(reference,catalog:catalog),style:shelf.style(reference))
                    }.buttonStyle(.plain).draggable(FolderDrag(member:reference,origin:folder.id).text)
                    Spacer()
                    Button("Customize") { styleItem=reference }
                    Button("Remove") { shelf.remove(reference,from:folder.id) }.disabled(hub.bundleStatus(folder)=="Running" || shelf.runningBundle != nil)
                }
            }
            HStack {
                Text("corvus-hub://folder/"+folder.id).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                Button("Copy Raycast URL") { copyRaycast(folder) }
                Button("Export Raycast command…") { exportRaycast(folder) }
            }
            if folder.bundle {
                bundleContents(folder)
                Button("Export Git bundle…") { exportBundle(folder) }.disabled(exporting)
                if exported != nil { Button("Publish using App Forge…") { publishConfirm=true }.disabled(exporting) }
                if exporting { ProgressView().controlSize(.small) }
            }
        }
        .padding(12)
        .font(style.font.isEmpty ? .body:.custom(style.font,size:Double(style.size)))
        .tint(accent)
        .background(LinearGradient(colors:[start,end],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:12))
        .dropDestination(for:String.self) { sources,_ in
            let parsed=sources.compactMap(FolderDrag.parse)
            parsed.forEach {shelf.add($0.member,to:folder.id)}
            return !parsed.isEmpty
        }
    }

    private func bundleContents(_ folder:HubFolder) -> some View {
        let modules=Collections.modules(in:folder,folders:shelf.folders,modules:hub.modules)
        let state=hub.bundleStatus(folder)
        return VStack(alignment:.leading,spacing:12) {
            Divider()
            HStack {
                Health(state:state)
                Text(state).bold()
                Spacer()
                Button("Start bundle") { hub.runBundle(folder,start:true) }.disabled(shelf.runningBundle != nil)
                Button("Stop bundle") { hub.runBundle(folder,start:false) }.disabled(shelf.runningBundle != nil)
            }
            ForEach(modules) { module in
                DisclosureGroup {
                    if module.id=="keys" { KeysView().frame(height:430) }
                    else if module.id=="windows" { WindowsView(visible:true).frame(height:500) }
                    else if module.id=="whitney" { WhitneyView(hub:hub).frame(height:300) }
                    else if module.keys.isEmpty { Text("This module has no declared settings.").foregroundStyle(.secondary) }
                    else { SchemaView(hub:hub,module:module) }
                } label: {
                    HStack { Health(state:hub.states[module.id]); Text(module.id=="windows" ? "AeroSpace" : module.id=="keys" ? "Karabiner" : module.name) }
                }
            }
        }
    }

    private func copyRaycast(_ folder:HubFolder) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("corvus-hub://folder/"+folder.id,forType:.string)
        shelf.message="Raycast Quicklink copied."
    }

    private func exportRaycast(_ folder:HubFolder) {
        let panel=NSSavePanel()
        panel.nameFieldStringValue=folder.id+".sh"
        guard panel.runModal() == .OK,let url=panel.url else { return }
        let title=folder.name.components(separatedBy:.newlines).joined(separator:" ")
        let source="""
        #!/bin/bash
        # @raycast.schemaVersion 1
        # @raycast.title \(title)
        # @raycast.mode silent
        # @raycast.packageName Corvus Hub

        /usr/bin/open 'corvus-hub://folder/\(folder.id)'
        """
        do {
            try source.write(to:url,atomically:true,encoding:.utf8)
            try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:url.path)
            shelf.message="Raycast command exported."
        } catch { shelf.message=error.localizedDescription }
    }

    private func importTheme() {
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.plainText,UTType(filenameExtension:"toml") ?? .plainText]
        guard panel.runModal() == .OK,let url=panel.url else { return }
        do { try shelf.importTheme(String(contentsOf:url,encoding:.utf8)) }
        catch { shelf.message=error.localizedDescription }
    }

    private func exportTheme() {
        let panel=NSSavePanel()
        panel.nameFieldStringValue="corvus-theme.toml"
        guard panel.runModal() == .OK,let url=panel.url else { return }
        do { try shelf.themeFile().write(to:url,atomically:true,encoding:.utf8);shelf.message="Theme exported." }
        catch { shelf.message=error.localizedDescription }
    }

    private func refreshHistory() {
        Task { do { snapshots=try await CollectionExport.historyList() }
            catch { shelf.message=error.localizedDescription } }
    }

    private func exportBundle(_ folder:HubFolder) {
        let panel=NSSavePanel()
        panel.nameFieldStringValue=folder.id+"-bundle"
        guard panel.runModal() == .OK,let url=panel.url else { return }
        let modules=Collections.modules(in:folder,folders:shelf.folders,modules:hub.modules)
        exporting=true
        Task {
            defer { exporting=false }
            do {
                try await CollectionExport.bundle(folder,modules,at:url)
                exported=url;shelf.message="Bundle repository exported to "+url.path
            }
            catch { shelf.message=error.localizedDescription }
        }
    }
    private func publishBundle() {
        guard let exported else { return }
        exporting=true
        Task {
            defer { exporting=false }
            do { shelf.message=try await CollectionExport.publish(exported) }
            catch { shelf.message=error.localizedDescription }
        }
    }
}

struct StyleEditor: View {
    @ObservedObject var shelf:CollectionShelf
    let reference:String
    @State private var draft=ItemStyle()
    @State private var color=Color.green
    @State private var message=""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Text("Customize").font(.title2.bold())
            TextField("Name",text:$draft.name)
            TextField("Description",text:$draft.detail)
            TextField("Icon (emoji:, sf:, sprite:, or court:)",text:$draft.icon)
            HStack {
                Button("Upload PNG/GIF…") {
                    do { if let icon=try SpriteFiles.importImage() { draft.icon=icon } }
                    catch { message=error.localizedDescription }
                }
                Menu("Corvus Court") {
                    ForEach(CourtArt.names, id: \.self) { name in
                        Button(name.capitalized) { draft.icon = "court:" + name }
                    }
                }
                CollectionIcon(code:draft.icon,fallback:"folder")
            }
            TextField("Color hex",text:$draft.color)
            ColorPicker("Pick color",selection:$color,supportsOpacity:false)
                .onChange(of:color) { _,value in draft.color=colorHex(value) }
            HStack {
                Button("Save to palette") { shelf.saveColor(draft.color) }
                ForEach(Array(shelf.palette.prefix(12)),id:\.self) { value in
                    Button { draft.color=value } label: {
                        Circle().fill(SpriteFiles.hex(value).map {Color(nsColor:$0)} ?? .gray).frame(width:15,height:15)
                    }.help(value)
                }
            }
            TextField("Font",text:$draft.font)
            TextField("Background hex",text:$draft.background)
            TextField("Gradient end hex",text:$draft.gradient)
            TextField("Accent hex",text:$draft.accent)
            Stepper("Sidebar size \(draft.size)",value:$draft.size,in:10...28)
            Stepper("Sort order \(draft.order)",value:$draft.order,in:-500...500)
            Toggle("Hidden",isOn:$draft.hidden)
            Toggle("Pinned",isOn:$draft.pinned)
            HStack {
                Button("Cancel") { dismiss() }
                Button("Save appearance") { if shelf.apply(draft,to:reference) { dismiss() } else { message=shelf.message } }.buttonStyle(.borderedProminent)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
        }.padding(18).frame(width:500,height:550)
            .onAppear { draft=shelf.style(reference) }
    }
}
