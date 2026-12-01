import Foundation

struct CollectionSnapshot: Codable {
    let sections: [String:[String:String]]
    let sprites: [String:Data]
}

enum CollectionExport {
    static var history: URL { HubPaths.root.appendingPathComponent("snapshots",isDirectory:true) }

    static func snapshot(_ snapshot:CollectionSnapshot) async throws -> String {
        let path=history
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if !FileManager.default.fileExists(atPath:path.appendingPathComponent(".git").path) {
            _=try await git(["init","-b","main"],at:path)
        }
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        try encoder.encode(snapshot).write(to:path.appendingPathComponent("collections.json"),options:.atomic)
        _=try await git(["add","--","collections.json"],at:path)
        let staged=try await git(["diff","--cached","--name-only"],at:path)
        if !staged.isEmpty {
            _=try await git(["-c","user.name=Corvus Hub","-c","user.email=corvus@localhost","commit","-m","Snapshot Hub collections"],at:path)
        }
        return try await git(["rev-parse","--short","HEAD"],at:path).trimmingCharacters(in:.whitespacesAndNewlines)
    }

    static func historyList() async throws -> [String] {
        guard FileManager.default.fileExists(atPath:history.appendingPathComponent(".git").path) else { return [] }
        let output=try await git(["log","-20","--format=%h %s"],at:history)
        return output.split(separator:"\n").map(String.init)
    }

    static func restore(_ sha:String) async throws -> CollectionSnapshot {
        guard sha.range(of:"^[0-9a-f]{7,40}$",options:.regularExpression) != nil else { throw HubError("Invalid snapshot ID.") }
        let raw=try await git(["show",sha+":collections.json"],at:history,limit:8_000_000)
        return try JSONDecoder().decode(CollectionSnapshot.self,from:Data(raw.utf8))
    }

    static func bundle(_ folder:HubFolder,_ modules:[Module],at path:URL) async throws {
        guard !modules.isEmpty else { throw HubError("Add at least one module to this bundle.") }
        var entries:[(Module,String)]=[]
        for module in modules {
            let url: String?
            if Hub.githubSlug(module.source) != nil { url=module.source }
            else {
                url=["windows":"https://github.com/nikitabobko/AeroSpace","keys":"https://github.com/pqrs-org/Karabiner-Elements",
                     "whitney":"https://github.com/gabe-maxxing/stayawake"][module.id]
            }
            guard let url else { throw HubError("Configure a GitHub source for "+module.name+" first.") }
            entries.append((module,url))
        }
        guard !FileManager.default.fileExists(atPath:path.path) else { throw HubError("Choose a new export directory.") }
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
        _=try await git(["init","-b","main"],at:path)
        var manifest=try Manifest()
        manifest.set("name",folder.name)
        manifest.set("modules",modules.map(\.id))
        for (module,url) in entries {
            _=try await git(["submodule","add","--",url,"modules/"+module.id],at:path,timeout:180)
            manifest.set("source",url,section:"modules."+module.id)
            manifest.set("checkout","modules/"+module.id,section:"modules."+module.id)
        }
        try HubPaths.write(manifest.source,to:path.appendingPathComponent("bundle.toml"))
        try HubPaths.write("# "+folder.name+"\n\nClone with `git clone --recurse-submodules`. Each submodule retains its own license.\n",
                           to:path.appendingPathComponent("README.md"))
        _=try await git(["add","--","bundle.toml","README.md"],at:path)
        _=try await git(["-c","user.name=Corvus Hub","-c","user.email=corvus@localhost","commit","-m","Export Hub bundle"],at:path)
    }

    static func publish(_ path:URL) async throws -> String {
        let name=path.lastPathComponent
        guard Module.validID(name),FileManager.default.fileExists(atPath:path.appendingPathComponent("bundle.toml").path),
              FileManager.default.fileExists(atPath:path.appendingPathComponent(".git").path)
        else { throw HubError("Use a lowercase GitHub-compatible name for the export directory.") }
        let manifest=try Manifest(String(contentsOf:path.appendingPathComponent("bundle.toml"),encoding:.utf8))
        for module in manifest.read([String].self,"modules") ?? [] {
            guard let source=manifest.read(String.self,"source",section:"modules."+module),
                  let repo=Hub.githubSlug(source) else { throw HubError("Invalid bundle source.") }
            let visibility=try await Commands.run(["gh","repo","view",repo,"--json","visibility","--jq",".visibility"],timeout:20)
            guard visibility.trimmingCharacters(in:.whitespacesAndNewlines)=="PUBLIC" else {
                throw HubError("A public bundle requires public submodules.")
            }
        }
        let login=try await Commands.run(["gh","api","user","--jq",".login"],timeout:20).trimmingCharacters(in:.whitespacesAndNewlines)
        let slug=login+"/"+name
        guard Hub.githubSlug("https://github.com/"+slug) != nil else { throw HubError("Could not verify the GitHub account.") }
        return try await Commands.run(["gh","repo","create",slug,"--public","--source=.","--remote=origin","--push"],in:path,timeout:90)
    }

    private static func git(_ args:[String],at path:URL,timeout:Double=30,limit:Int=65_536) async throws -> String {
        try await Commands.run(["git","-c","core.hooksPath=/dev/null"]+args,in:path,timeout:timeout,byteLimit:limit)
    }
}

extension CollectionShelf {
    func saveSnapshot() {
        guard !snapshotBusy else { return }
        guard let disk=try? String(contentsOf:hub.configURL,encoding:.utf8),disk==hub.themeText,
              let source=try? Manifest(disk) else { message="Save or reload Settings before taking a snapshot.";return }
        snapshotBusy=true
        let sections=source.sections.filter { $0.key.hasPrefix("folders.") || $0.key=="theme" || $0.key.hasPrefix("theme.") }
        let snapshot=CollectionSnapshot(sections:sections,sprites:SpriteFiles.snapshot())
        Task {
            defer { snapshotBusy=false }
            do { message="Saved snapshot "+(try await CollectionExport.snapshot(snapshot)) }
            catch { message=error.localizedDescription }
        }
    }

    func restoreSnapshot(_ id:String) {
        guard !snapshotBusy,!hub.hasActiveBundle,runningBundle==nil else { message="Stop active bundles before restoring.";return }
        snapshotBusy=true
        Task {
            defer { snapshotBusy=false }
            do {
                let snapshot=try await CollectionExport.restore(id)
                let disk=try String(contentsOf:hub.configURL,encoding:.utf8)
                guard disk==hub.themeText,!hub.hasActiveBundle,runningBundle==nil else { throw HubError("Save Settings and stop active bundles before restoring.") }
                let old=try Manifest(disk)
                var candidate=old
                candidate.sections=candidate.sections.filter { !$0.key.hasPrefix("folders.") && $0.key != "theme" && !$0.key.hasPrefix("theme.") }
                for (key,value) in snapshot.sections where key.hasPrefix("folders.") || key=="theme" || key.hasPrefix("theme.") {
                    candidate.sections[key]=value
                }
                try Collections.validate(Collections.folders(candidate))
                try SpriteFiles.validate(snapshot.sprites)
                guard mutate({ $0=candidate }) else { return }
                do {
                    try SpriteFiles.restore(snapshot.sprites)
                    message="Restored snapshot "+id+"."
                } catch {
                    try HubPaths.write(disk,to:hub.configURL)
                    try hub.loadTheme()
                    hub.menuBar.configure()
                    throw error
                }
            } catch { message=error.localizedDescription }
        }
    }
}
