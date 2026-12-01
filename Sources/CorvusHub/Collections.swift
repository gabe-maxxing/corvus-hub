import Foundation
import SwiftUI

struct HubFolder: Identifiable {
    let id: String
    var name: String
    var bundle: Bool
    var menuBar: Bool
    var members: [String]
    var reference: String { "folder:" + id }
}

struct ItemStyle: Equatable {
    var name = ""
    var detail = ""
    var icon = ""
    var color = ""
    var gradient = ""
    var font = ""
    var background = ""
    var accent = ""
    var size = 14
    var order = 0
    var hidden = false
    var pinned = false
}

struct CollectionItem: Identifiable {
    let id: String
    let name: String
    let icon: String
}

enum Collections {
    static let desk=HubFolder(id:"desk",name:"Desk",bundle:true,menuBar:false,
                              members:["module:windows","module:keys","module:whitney"])

    static func folders(_ config: Manifest) -> [HubFolder] {
        config.sections.keys.sorted().compactMap { section in
            guard section.hasPrefix("folders.") else { return nil }
            let id = String(section.dropFirst(8))
            guard Module.validID(id) else { return nil }
            var seen = Set<String>()
            let members = (config.read([String].self, "members", section: section) ?? []).filter { seen.insert($0).inserted }
            return HubFolder(id: id, name: config.read(String.self,"name",section:section) ?? id,
                             bundle: config.read(Bool.self,"bundle",section:section) ?? false,
                             menuBar: config.read(Bool.self,"menu_bar",section:section) ?? false,members:members)
        }
    }

    static func styleSection(_ id: String) -> String {
        "theme.items." + id.utf8.map { String(format:"%02x",$0) }.joined()
    }

    static func readStyle(_ id: String, config: Manifest) -> ItemStyle {
        let section = styleSection(id)
        func field<T: Decodable>(_ type: T.Type,_ key: String,_ fallback: T) -> T {
            config.read(type,key,section:section) ?? fallback
        }
        let size = min(28,max(10,field(Int.self,"size",14)))
        return ItemStyle(name:field(String.self,"name",""),detail:field(String.self,"description",""),
                         icon:field(String.self,"icon",""),color:field(String.self,"color",""),
                         gradient:field(String.self,"gradient",""),font:field(String.self,"font",""),
                         background:field(String.self,"background",""),accent:field(String.self,"accent",""),
                         size:size,order:field(Int.self,"order",0),hidden:field(Bool.self,"hidden",false),
                         pinned:field(Bool.self,"pinned",false))
    }

    static func writeStyle(_ style: ItemStyle, id: String, config: inout Manifest) {
        let section = styleSection(id)
        for (key,value) in [("name",style.name),("description",style.detail),("icon",style.icon),("color",style.color),
                            ("gradient",style.gradient),("font",style.font),("background",style.background),("accent",style.accent)] {
            config.set(key,value,section:section)
        }
        config.set("reference",id,section:section)
        config.set("size",style.size,section:section)
        config.set("order",style.order,section:section)
        config.set("hidden",style.hidden,section:section)
        config.set("pinned",style.pinned,section:section)
    }

    static func write(_ folder: HubFolder, into config: inout Manifest) {
        let section = "folders." + folder.id
        config.set("name",folder.name,section:section)
        config.set("bundle",folder.bundle,section:section)
        config.set("menu_bar",folder.menuBar,section:section)
        config.set("members",folder.members,section:section)
    }

    static func validate(_ folders: [HubFolder]) throws {
        let byID = Dictionary(uniqueKeysWithValues: folders.map { ($0.reference,$0) })
        var done = Set<String>()
        var visiting = Set<String>()
        func visit(_ id: String) throws {
            if done.contains(id) { return }
            guard visiting.insert(id).inserted else { throw HubError("Folders cannot contain themselves.") }
            for child in byID[id]?.members ?? [] where child.hasPrefix("folder:") {
                guard byID[child] != nil else { throw HubError("A nested folder is missing.") }
                try visit(child)
            }
            visiting.remove(id)
            done.insert(id)
        }
        for folder in folders { try visit(folder.reference) }
    }

    static func modules(in folder: HubFolder, folders: [HubFolder], modules: [Module]) -> [Module] {
        let byID = Dictionary(uniqueKeysWithValues: folders.map { ($0.reference,$0) })
        let byModule = Dictionary(uniqueKeysWithValues: modules.map { ("module:"+$0.id,$0) })
        var seen = Set<String>()
        var result: [Module] = []
        func visit(_ id: String) {
            guard seen.insert(id).inserted else { return }
            if let folder = byID[id] { folder.members.forEach(visit) }
            else if let module = byModule[id] { result.append(module) }
        }
        visit(folder.reference)
        return result
    }

    static func graph(_ folders: [HubFolder], named: [String:CollectionItem], config: Manifest, db: BrainStore) throws {
        try db.transaction {
            let ids = Set(folders.map { "collection:"+$0.id })
            for row in try db.query("SELECT id FROM nodes WHERE id LIKE 'collection:%'") {
                guard let id=row["id"] else { continue }
                try db.run("DELETE FROM edges WHERE source=? AND kind='contains'",[id])
                if !ids.contains(id) {
                    try db.run("DELETE FROM edges WHERE source=? OR target=?",[id,id])
                    try db.run("DELETE FROM nodes WHERE id=?",[id])
                }
            }
            for folder in folders {
                let style=readStyle(folder.reference,config:config)
                try db.put(BrainNode(id:"collection:"+folder.id,type:folder.bundle ? "bundle" : "folder",agent:"collections",
                                     raw_text:(style.name.isEmpty ? folder.name : style.name) + (style.detail.isEmpty ? "" : "\n"+style.detail)))
                try db.run("UPDATE nodes SET type=? WHERE id=?",[folder.bundle ? "bundle" : "folder","collection:"+folder.id])
            }
            for folder in folders {
                for member in folder.members {
                    let target: String
                    if member.hasPrefix("folder:") { target="collection:"+String(member.dropFirst(7)) }
                    else if member.hasPrefix("node:") {
                        target=String(member.dropFirst(5))
                        guard try !db.query("SELECT id FROM nodes WHERE id=?",[target]).isEmpty else { continue }
                    } else {
                        target="collection-item:"+member
                        try db.put(BrainNode(id:target,type:member.hasPrefix("module:") ? "module" : "file",agent:"collections",
                                             raw_text:named[member]?.name ?? member))
                    }
                    try db.link("collection:"+folder.id,target,"contains")
                }
            }
            for row in try db.query("SELECT id FROM nodes WHERE id LIKE 'collection-item:%' AND NOT EXISTS (SELECT 1 FROM edges WHERE edges.target=nodes.id OR edges.source=nodes.id)") {
                if let id=row["id"] { try db.run("DELETE FROM nodes WHERE id=?",[id]) }
            }
        }
    }
}

@MainActor
final class CollectionShelf: ObservableObject {
    @Published var folders: [HubFolder] = []
    @Published var message = ""
    @Published var selection: String?
    @Published var runningBundle: String?
    @Published var snapshotBusy=false
    private var config = try! Manifest()
    unowned let hub: Hub
    init(_ hub: Hub) { self.hub=hub }

    func load(_ source: String) {
        do {
            let config=try Manifest(source)
            let folders=Collections.folders(config)
            try Collections.validate(folders)
            self.config=config
            self.folders=folders
            project()
        } catch { message=error.localizedDescription }
    }

    func style(_ id: String) -> ItemStyle { Collections.readStyle(id,config:config) }

    func folderStyle(_ id:String) -> ItemStyle {
        var result=style("folder:"+id)
        var child="folder:"+id
        var visited=Set<String>()
        while let parent=folders.first(where:{$0.members.contains(child)}),visited.insert(parent.id).inserted {
            let inherited=style(parent.reference)
            if result.font.isEmpty { result.font=inherited.font }
            if result.background.isEmpty { result.background=inherited.background }
            if result.accent.isEmpty { result.accent=inherited.accent }
            child=parent.reference
        }
        return result
    }

    func project() {
        guard let db=hub.brain.store else { return }
        do {
            var names:[String:CollectionItem]=[:]
            for item in catalog() { names[item.id]=item }
            try Collections.graph(folders,named:names,config:config,db:db)
            hub.brain.tick(force:true)
        } catch { message=error.localizedDescription }
    }

    func catalog() -> [CollectionItem] {
        var list=HubPage.allCases.map { CollectionItem(id:"page:"+$0.rawValue,name:$0.rawValue,icon:$0.icon) }
        list += BarItem.allCases.map { CollectionItem(id:"menu:"+$0.rawValue,name:$0.title,icon:$0.symbol) }
        list += hub.modules.map { CollectionItem(id:"module:"+$0.id,name:$0.name,icon:"shippingbox") }
        list += folders.map { CollectionItem(id:$0.reference,name:$0.name,icon:$0.bundle ? "square.stack.3d.up" : "folder") }
        list += ["Open","Focus","Deep work"].map { CollectionItem(id:"mode:"+$0,name:$0,icon:"scope") }
        if let db=hub.brain.store,
           let nodes=try? db.query("SELECT id,type,agent,substr(raw_text,1,100) AS title FROM nodes WHERE type IN ('agent','chat','note','reminder','file','task') AND id NOT LIKE 'collection-%' ORDER BY created_at DESC LIMIT 300") {
            list += nodes.compactMap { row in
                guard let id=row["id"] else { return nil }
                let title=row["title"]?.split(separator:"\n").first.map(String.init) ?? id
                return CollectionItem(id:"node:"+id,name:title,icon:"circle.hexagongrid")
            }
        }
        return list
    }

    func item(_ id:String,catalog:[CollectionItem]) -> CollectionItem {
        let item=catalog.first { $0.id==id } ?? CollectionItem(id:id,name:id,icon:"questionmark.square")
        let name=style(id).name
        return CollectionItem(id:id,name:name.isEmpty ? item.name : name,icon:item.icon)
    }

    func create(_ name:String,bundle:Bool=false,inside parent:String?=nil) {
        let name=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        mutate { config in
            let id="f-"+UUID().uuidString.lowercased()
            let folder=HubFolder(id:id,name:String(name.prefix(120)),bundle:bundle,menuBar:false,members:[])
            Collections.write(folder,into:&config)
            if let parent,var target=Collections.folders(config).first(where:{$0.id==parent}) {
                target.members.append(folder.reference)
                Collections.write(target,into:&config)
            }
            selection=id
        }
    }

    func desk() {
        if let existing=folders.first(where:{$0.id=="desk"}) { selection=existing.id;return }
        mutate { config in
            Collections.write(Collections.desk,into:&config)
            selection="desk"
        }
    }

    func update(_ id:String,change:(inout HubFolder)->Void) {
        mutate { config in
            guard var folder=Collections.folders(config).first(where:{$0.id==id}) else { return }
            change(&folder)
            Collections.write(folder,into:&config)
        }
    }

    func add(_ id:String,to folder:String) {
        guard !id.isEmpty,id.utf8.count<=1024 else { return }
        let known=catalog().contains(where:{$0.id==id}) || folders.contains { $0.members.contains(id) }
        let node=id.hasPrefix("node:") &&
            ((try? hub.brain.store?.query("SELECT id FROM nodes WHERE id=?",[String(id.dropFirst(5))]))?.isEmpty == false)
        guard known || node else { return }
        update(folder) { if !$0.members.contains(id) { $0.members.append(id) } }
    }

    func remove(_ id:String,from folder:String) { update(folder) { $0.members.removeAll { $0==id } } }

    @discardableResult func apply(_ style:ItemStyle,to id:String) -> Bool {
        mutate { Collections.writeStyle(style,id:id,config:&$0) }
    }

    func open(_ item:String) {
        if item.hasPrefix("folder:") { selection=String(item.dropFirst(7));hub.requestPage(.folders) }
        else if item.hasPrefix("menu:") { hub.requestPage(.menuSettings) }
        else if item.hasPrefix("page:"),let page=HubPage(rawValue:String(item.dropFirst(5))) { hub.requestPage(page) }
        else if item.hasPrefix("module:") { hub.requestModule=String(item.dropFirst(7));hub.requestPage(.modules) }
        else if item.hasPrefix("node:") { hub.brain.graphSelection=String(item.dropFirst(5));hub.requestPage(.graph) }
        else if item.hasPrefix("mode:") { try? hub.updateBarSetting("lock_in_mode",value:String(item.dropFirst(5))) }
    }

    @discardableResult func mutate(_ edit:(inout Manifest)throws -> Void) -> Bool {
        do {
            let disk=try String(contentsOf:hub.configURL,encoding:.utf8)
            guard disk==hub.themeText else { throw HubError("Save or reload the Settings draft first.") }
            let original=try Manifest(disk)
            var next=original
            try edit(&next)
            try Collections.validate(Collections.folders(next))
            try hub.validateBundleEdits(next)
            let changed=Set(original.sections.keys).union(next.sections.keys).filter {
                original.sections[$0] != next.sections[$0]
            }
            guard !changed.isEmpty else { return true }
            let source=Self.replace(disk,sections:Set(changed),with:next)
            guard try Manifest(source).sections==next.sections else { throw HubError("The updated configuration did not round-trip.") }
            try HubPaths.write(source,to:hub.configURL)
            try hub.loadTheme()
            hub.menuBar.configure()
            message=""
            return true
        } catch { message=error.localizedDescription;return false }
    }

    private static func replace(_ raw:String,sections:Set<String>,with next:Manifest) -> String {
        var section=""
        var result:[String]=[]
        for line in raw.components(separatedBy:"\n") {
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            if trimmed.first=="[",let end=trimmed.firstIndex(of:"]") { section=String(trimmed[trimmed.index(after:trimmed.startIndex)..<end]) }
            if !sections.contains(section) { result.append(line) }
        }
        var selected=try! Manifest()
        selected.sections=next.sections.filter { sections.contains($0.key) }
        return result.joined(separator:"\n")+"\n\n"+selected.source
    }

    func themeFile() -> String {
        var result=try! Manifest()
        result.sections=config.sections.filter { $0.key=="theme" || $0.key.hasPrefix("theme.items.") || $0.key=="theme.palette" }
        return result.source
    }

    func importTheme(_ source:String) throws {
        let incoming=try Manifest(source)
        mutate { next in
            for (key,value) in incoming.sections where key=="theme" || key.hasPrefix("theme.items.") || key=="theme.palette" {
                next.sections[key]=value
            }
        }
    }

    var palette:[String] { config.read([String].self,"colors",section:"theme.palette") ?? [] }
    func saveColor(_ color:String) {
        guard color.range(of:"^#[0-9A-Fa-f]{6}$",options:.regularExpression) != nil else { return }
        mutate { next in
            var values=next.read([String].self,"colors",section:"theme.palette") ?? []
            if !values.contains(color) { values.append(color) }
            next.set("colors",values,section:"theme.palette")
        }
    }
}
