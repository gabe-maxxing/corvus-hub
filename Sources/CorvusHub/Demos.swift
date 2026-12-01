import Foundation

@MainActor
enum Demos {
    static func run(_ args: [String]) async -> Int32 {
        do {
            let brain = BrainModel()
            brain.open()
            guard let db=brain.store else { throw HubError(brain.error) }
            switch args.first {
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
