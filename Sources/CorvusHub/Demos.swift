import AppKit
import Foundation

@MainActor
enum Demos {
    static func run(_ args: [String]) async -> Int32 {
        do {
            let brain = BrainModel()
            brain.open()
            guard let db=brain.store else { throw HubError(brain.error) }
            switch args.first {
            case "--demo-github-inbox":
                guard ProcessInfo.processInfo.environment["CORVUS_HUB_HOME"] != nil else {
                    throw HubError("Set an isolated CORVUS_HUB_HOME for the GitHub inbox demo.")
                }
                let data = Data(#"{"id":"42","reason":"mention","unread":true,"subject":{"title":"Fixture","type":"PullRequest","url":"https://api.github.com/repos/example/project/pulls/42"},"repository":{"full_name":"example/project"}}"#.utf8)
                let sample = try JSONDecoder().decode(GitHubThread.self, from: data)
                guard sample.destination.absoluteString == "https://github.com/example/project/pull/42",
                      GitHubInbox.repositoryURL("example/..") == nil, !GitHubInbox.validNumber("42/"),
                      GitHubInbox.repositoryName("https://github.com/gabe-maxxing/corvus-hub.git") == "gabe-maxxing/corvus-hub",
                      GitHubInbox.repositoryName("https://github.com/gabe-maxxing/corvus-hub/pulls") == nil,
                      GitHubInbox.repositoryName("https://github.com.evil.example/gabe-maxxing/corvus-hub") == nil else {
                    throw HubError("GitHub notification links did not validate correctly.")
                }
                if args.contains("--fixture") {
                    print("Verified offline GitHub repository and notification links.")
                } else {
                    let threads = try await GitHubInbox.read()
                    print("Verified GitHub links and read \(threads.count) unread GitHub notifications. No threads modified.")
                }
            case "--demo-personal-selection":
                guard ProcessInfo.processInfo.environment["CORVUS_HUB_HOME"] != nil else {
                    throw HubError("Set an isolated CORVUS_HUB_HOME for the personal selection demo.")
                }
                for kind in ["note", "reminder"] {
                    try db.run("INSERT INTO selections VALUES(?,?)", [kind, "fixture"])
                    try db.put(BrainNode(id: kind + ":known", type: kind, agent: "icloud", raw_text: "Existing", project: "fixture"))
                    try db.put(BrainNode(id: kind + ":unrelated", type: kind, agent: "icloud", raw_text: "Other", project: "other"))
                }
                try PersonalSync.migrateItemSelections(in: db)
                for kind in ["note", "reminder"] {
                    try db.put(BrainNode(id: kind + ":later", type: kind, agent: "icloud", raw_text: "Later", project: "fixture"))
                }
                try PersonalSync.migrateItemSelections(in: db)
                let migrated = try db.query("SELECT integration,id FROM selections WHERE integration IN ('note:item','reminder:item') ORDER BY integration")
                guard migrated == [["integration":"note:item", "id":"known"],["integration":"reminder:item", "id":"known"]] else {
                    throw HubError("Legacy migration selected unrelated or future iCloud items.")
                }
                try db.run("INSERT INTO selections VALUES('note:item','other-folder')")
                try PersonalSync.writeItemSelection(in: db, kind: "note", visible: ["known", "fresh"], selected: ["fresh"])
                let chosen = try db.query("SELECT id FROM selections WHERE integration='note:item' ORDER BY id").compactMap { $0["id"] }
                let removed = try db.query("SELECT id FROM nodes WHERE id='note:known'")
                let unrelated = try db.query("SELECT id FROM nodes WHERE id='note:unrelated'")
                guard chosen == ["fresh", "other-folder"], removed.isEmpty, unrelated.count == 1 else {
                    throw HubError("Per-item changes affected another selection or failed to remove the unchecked copy.")
                }
                print("Verified migration, explicit selection and removal scoped to a single source.")
            case "--demo-collections":
                guard ProcessInfo.processInfo.environment["CORVUS_HUB_HOME"] != nil else {
                    throw HubError("Set an isolated CORVUS_HUB_HOME for the collections demo.")
                }
                var cfg=try Manifest()
                Collections.write(Collections.desk,into:&cfg)
                let modules=try ["windows","keys","whitney"].map { id -> Module in
                    Module(id:id,folder:HubPaths.modules.appendingPathComponent(id),manifest:try Manifest(Hub.builtins[id] ?? ""))
                }
                var folder=HubFolder(id:"workspace",name:"Workspace",bundle:false,menuBar:false,members:["folder:desk","module:keys"])
                Collections.write(folder,into:&cfg)
                let folders=Collections.folders(cfg)
                try Collections.validate(folders)
                guard Collections.modules(in:folder,folders:folders,modules:modules).map(\.id)==["windows","keys","whitney"] else {
                    throw HubError("Nested references failed to deduplicate.")
                }
                let refs=modules.map { CollectionItem(id:"module:"+$0.id,name:$0.name,icon:"shippingbox") }
                try Collections.graph(folders,named:Dictionary(uniqueKeysWithValues:refs.map{($0.id,$0)}),config:cfg,db:db)
                guard try db.query("SELECT target FROM edges WHERE source='collection:desk' AND kind='contains'").count==3 else {
                    throw HubError("Desk graph is incomplete.")
                }
                var cyclic=cfg
                folder.members=["folder:workspace"]
                Collections.write(folder,into:&cyclic)
                var rejected=false
                do { try Collections.validate(Collections.folders(cyclic)) } catch { rejected=true }
                guard rejected else { throw HubError("Cycle was accepted.") }
                let sha=try await CollectionExport.snapshot(CollectionSnapshot(sections:cfg.sections,sprites:[:]))
                let restored=try await CollectionExport.restore(sha)
                guard restored.sections==cfg.sections else { throw HubError("Snapshot changed configuration.") }
                print("Verified Desk graph, shared membership, cycle rejection and Git snapshot "+sha+".")
                let hub=Hub()
                let testModule=Module(id:"sleeper",folder:HubPaths.modules.appendingPathComponent("sleeper"),
                                      manifest:try Manifest(#"start = ["/bin/sleep","8"]"#))
                try FileManager.default.createDirectory(at:testModule.folder,withIntermediateDirectories:true)
                hub.modules=[testModule]
                let first=HubFolder(id:"test-a",name:"Test A",bundle:true,menuBar:false,members:["module:sleeper"])
                let second=HubFolder(id:"test-b",name:"Test B",bundle:true,menuBar:false,members:["module:sleeper"])
                var settings=try Manifest()
                Collections.write(first,into:&settings);Collections.write(second,into:&settings)
                hub.shelf.load(settings.source)
                for (test,starting) in [(first,true),(second,true),(first,false),(second,false)] {
                    hub.runBundle(test,start:starting)
                    while hub.shelf.runningBundle != nil { try await Task.sleep(for:.milliseconds(50)) }
                    let expected=(test.id==second.id && !starting) ? "Stopped" : "Running"
                    guard hub.states[testModule.id]==expected else { throw HubError("Shared bundle ownership failed.") }
                }
                print("Shared module stayed running for its second owner and stopped after the last owner.")
                if args.count>1 {
                    try await CollectionExport.bundle(Collections.desk,modules,at:URL(fileURLWithPath:args[1]))
                    print("Exported Desk Git bundle.")
                }
            case "--demo-os-variant":
                guard ProcessInfo.processInfo.environment["CORVUS_HUB_HOME"] != nil, args.count == 2 else {
                    throw HubError("Set an isolated CORVUS_HUB_HOME and provide a Noctis checkout.")
                }
                let destination = HubPaths.root.appendingPathComponent("Nightglass")
                let variant = OSVariant(name: "Nightglass", accent: "#AA88FF", background: "#15111A", court: ["Rook", "Iris"])
                try await variant.export(from: URL(fileURLWithPath: args[1]), to: destination)
                let console = try String(contentsOf: destination.appendingPathComponent("src/console.rs"), encoding: .utf8)
                let shell = try String(contentsOf: destination.appendingPathComponent("src/shell.rs"), encoding: .utf8)
                guard console.contains("0xAA88FF"), console.contains("0x15111A"), console.contains("NIGHTGLASS"),
                      shell.contains("Rook | Iris") else {
                    throw HubError("The chosen source does not match the Noctis branding adapter.")
                }
                print(destination.path)
            case "--demo-studio":
                guard ProcessInfo.processInfo.environment["CORVUS_HUB_HOME"] != nil, args.count == 2 else {
                    throw HubError("Set an isolated CORVUS_HUB_HOME and provide a Git fixture checkout.")
                }
                let appearance = StudioAppearance("")
                let profile = try StudioArt.terminalProfile(appearance)
                let terminal = try PropertyListSerialization.propertyList(from: profile, options: [], format: nil) as? [String: Any]
                guard let text = terminal?["TextColor"] as? Data,
                      try NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: text) != nil else {
                    throw HubError("Terminal color archive could not be decoded.")
                }
                let art = StudioArt.render(PixelSprite.stamp(["#"], color: "#53DDA1").frames[0])
                guard art.contains("38;2;83;221;161"), art.split(separator: "\n").count == 16,
                      StudioArt.plain("a\u{1B}[0m") == "a[0m" else {
                    throw HubError("ANSI rendering or text cleanup failed.")
                }
                let variant = OSVariant(name: "Nightglass", accent: "#AA88FF", background: "#15111A", court: ["Rook", "Iris"])
                let destination = HubPaths.root.appendingPathComponent("Nightglass")
                try await variant.export(from: URL(fileURLWithPath: args[1]), to: destination)
                let branding = try Manifest(String(contentsOf: destination.appendingPathComponent("corvus-variant/branding.toml"), encoding: .utf8))
                guard branding.read([String].self, "court") == variant.court,
                      FileManager.default.fileExists(atPath: destination.appendingPathComponent("tracked.txt").path),
                      !FileManager.default.fileExists(atPath: destination.appendingPathComponent("private.txt").path) else {
                    throw HubError("OS variant did not export only committed files and the new branding.")
                }
                print("Verified Terminal profile, 32×32 ANSI art and isolated OS source export.")
            case "--demo-t3":
                guard ProcessInfo.processInfo.environment["CORVUS_HUB_HOME"] != nil else {
                    throw HubError("Set an isolated CORVUS_HUB_HOME for the T3 demo.")
                }
                let config = try String(contentsOf: HubPaths.root.appendingPathComponent("hub.toml"), encoding: .utf8)
                brain.configure(config)
                guard brain.agentLayer.enabled else { throw HubError("Enable the T3 route for this fixture.") }
                for seat in brain.agentLayer.seats {
                    print(seat.name + " · " + (await brain.agentLayer.authStatus(for: seat)))
                }
                let prior = Set(try db.query("SELECT id FROM nodes WHERE id LIKE 't3:%'").compactMap { $0["id"] })
                let seat = try brain.agentLayer.seat(for: "hub")
                brain.send("Reply with CORVUS READY followed by CHECK OK. Do not use any tools.",
                           agents: [seat.id], noise: 0, experiment: true)
                while brain.active { try await Task.sleep(for: .milliseconds(200)) }
                guard brain.error.isEmpty else { throw HubError(brain.error) }
                let rows = try db.query("SELECT id,status FROM nodes WHERE id LIKE 't3:%' AND type='chat'")
                guard let id = rows.first(where: { row in
                    row["status"] == "completed" && row["id"].map { !prior.contains($0) } == true
                })?["id"],
                      try db.query("SELECT source FROM edges WHERE target=? AND kind='parent_of'", [id]).count == 1 else {
                    throw HubError("T3 thread graph projection is missing.")
                }
                let experiments = try db.query("""
                    SELECT 1 FROM experiments x
                    JOIN edges e ON e.source=x.id AND e.kind='parent_of'
                    JOIN nodes n ON n.id=e.target AND n.status='completed'
                    WHERE x.acknowledged=1 AND x.agent=?
                    """, [seat.id])
                guard !experiments.isEmpty, AgentLayer.threadURL(node: id) != nil else {
                    throw HubError("T3 delegation did not produce its crow record and replay URL.")
                }
                print("Verified T3-backed Hub graph, bus and crow experiment for " + id)
            case "--demo-agents":
                let local = !args.contains("--live")
                let noise: Int
                if let index=args.firstIndex(of:"--noise"), args.indices.contains(index+1) {
                    noise=min(90,max(0,Int(args[index+1]) ?? 0))
                } else { noise=0 }
                brain.configure("[credits]\ncodex_daily_tokens = 20000\nclaude_daily_tokens = 20000")
                brain.send("Please review the following requirements: calculate 17 + 25. Return only the final answer and CHECK OK.",
                           agents:["codex","claude"],noise:noise,experiment:true,demo:local)
                while brain.active { try await Task.sleep(for:.milliseconds(150)) }
                guard brain.error.isEmpty else { throw HubError(brain.error) }
                print(brain.entries.last?.raw_text ?? "No response")
                let rows = try db.query("SELECT agent,codec,raw_tokens,sent_tokens,acknowledged,passed FROM experiments ORDER BY created_at DESC LIMIT 2")
                print(String(decoding:try JSONSerialization.data(withJSONObject:rows,options:[.sortedKeys]),as:UTF8.self))
                guard rows.count==2, rows.allSatisfy({ $0["acknowledged"]=="1" }) else { throw HubError("Two successful delegates were not observed.") }
            case "--demo-forge-setup":
                let wish = "Add an opt-in, local-only Stats telemetry exporter for Corvus Hub, with no change to default Stats behavior."
                let repo = try await Forge.add(url:"https://github.com/exelban/stats",wishes:wish,forkName:"corvus-stats",db:db)
                print("Seeded " + repo.id)
                let (title,draft) = try await Forge.draft(wish)
                let body = draft + """

                Fixed interface for this issue:
                - Implement in the existing Kit/module/reader.swift target. Use the existing Reader<T> callback and encode sample values through JSONEncoder.
                - When CORVUS_STATS_DIRECTORY is a nonempty absolute path, write snapshots atomically with JSON object keys "kind", "sampled_at" (Unix seconds), and "sample" (the encoded value).
                - Only export allowlisted reader keys and files: CPU@LoadReader -> cpu.json, GPU@InfoReader -> gpu.json, RAM@UsageReader -> ram.json, Disk@CapacityReader -> disk.json, Network@UsageReader -> network.json. No other readers or network requests.
                - The destination must already exist. Never write files unless opt-in is set. Keep upstream behavior with the variable unset.
                - Add a short contract to corvus/STATS_BRIDGE.md. Do not try to install Xcode. Use swiftc -frontend -parse to check the edited Swift file if available.
                """
                print(try await Forge.issue(repo,title:title,body:body,db:db))
            case "--demo-forge-build":
                guard args.count==2, let repo=try Forge.list(db).first(where:{ $0.id.hasSuffix("/corvus-stats") }) else {
                    throw HubError("Run setup, then pass the issue number.")
                }
                let (branch,review)=try await Forge.prepare(repo,number:args[1],db:db)
                print(String(review.prefix(2500)))
                print(try await Forge.publish(repo,number:args[1],branch:branch,db:db))
            default: throw HubError("Unknown demo.")
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
            return 1
        }
    }
}
