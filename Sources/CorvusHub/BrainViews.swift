import SwiftUI
import WebKit
import Charts

struct BrainChatView: View {
    @ObservedObject var brain: BrainModel
    @State private var delegates = Set<String>()
    @State private var experiment = false
    @State private var noise = 0.0
    @State private var auto = false

    private var availableDelegates: [String] {
        brain.agentLayer.enabled ? brain.agentLayer.seats.map(\.id) : ["codex", "claude", "grok", "deepseek", "free"]
    }

    private func delegateName(_ id: String) -> String {
        brain.agentLayer.seats.first(where: { $0.id == id })?.name ?? id.capitalized
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Orchestrator").font(.largeTitle.bold())
                Spacer()
                Button("Run local demo") {
                    brain.send("Please review the following requirements and return CHECK OK. Summarize the result: 2 + 2 = 4.",
                               agents: ["codex","claude"], noise: 0, experiment: true, demo: true)
                }.disabled(brain.active)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(brain.entries) { node in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(node.agent == "hub" ? "Orchestrator" : node.agent.capitalized).font(.caption.bold())
                            Text(node.raw_text).textSelection(.enabled)
                            let member = node.id.hasPrefix("collection:") ? "folder:"+String(node.id.dropFirst(11)) :
                                node.id.hasPrefix("collection-item:") ? String(node.id.dropFirst(16)) : "node:"+node.id
                            Label("Drag to a folder",systemImage:"folder.badge.plus")
                                .font(.caption).draggable("corvus-folder:"+Manifest.literal(["member":member])).frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(10).background(.quaternary.opacity(0.35),in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            HStack {
                Menu("Delegate") {
                    ForEach(availableDelegates, id: \.self) { agent in
                        Toggle(delegateName(agent), isOn: Binding(get: { delegates.contains(agent) }, set: {
                            if $0 { delegates.insert(agent) } else { delegates.remove(agent) }
                        }))
                    }
                }
                Text(availableDelegates.filter { delegates.contains($0) }.map(delegateName).joined(separator:", ")).foregroundStyle(.secondary)
                Toggle("Auto-plan",isOn:$auto).fixedSize()
                Toggle("Crow A/B", isOn: $experiment).fixedSize()
                if experiment {
                    Slider(value:$noise,in:0...90,step:5).frame(width:90)
                    Text("\(Int(noise))% noise")
                }
                Spacer()
            }
            TextEditor(text:$brain.draft).frame(height:75).border(.quaternary)
                .accessibilityLabel("Message to orchestrator")
            HStack {
                Button("Send") {
                    brain.send(brain.draft,agents:availableDelegates.filter { delegates.contains($0) },noise:Int(noise),experiment:experiment,auto:auto)
                    brain.draft = ""
                }.buttonStyle(.borderedProminent).disabled(brain.active || brain.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || brain.draft.utf8.count > 32000)
                if brain.active { ProgressView().controlSize(.small); Text("Working…") }
                if !brain.error.isEmpty { Text(brain.error).foregroundStyle(.red).textSelection(.enabled) }
            }
        }.padding(20)
    }
}

struct GraphView: View {
    @ObservedObject var brain: BrainModel
    @State private var text = ""
    @State private var agent = ""
    @State private var project = ""
    @State private var status = ""
    @State private var days = 0
    @State private var rows: [BrainNode] = []
    @State private var links: [BrainEdge] = []
    @State private var selected: String?
    @State private var reference = ""
    @State private var linkError = ""

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                TextField("Search text",text:$text)
                TextField("Agent",text:$agent)
                TextField("Project",text:$project)
                TextField("Status",text:$status)
                Picker("Date",selection:$days) {
                    Text("All time").tag(0); Text("Today").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
                }.fixedSize()
            }.padding(.horizontal,12)
            HSplitView {
                GraphWeb(nodes: rows, edges: links, select: { selected = $0 })
                    .frame(minWidth:320)
                if let node = rows.first(where:{ $0.id == selected }) {
                    ScrollView {
                        VStack(alignment:.leading,spacing:10) {
                            Text(node.agent + " · " + node.type).font(.headline)
                            Text(node.status + " · " + Date(timeIntervalSince1970:node.created_at).formatted())
                            Text("Tokens \(node.tokens_in) in / \(node.tokens_out) out")
                            Text(node.cost.map { $0.formatted(.currency(code:"USD")) } ?? "Cost unavailable")
                            Text(node.raw_text).textSelection(.enabled)
                            if let url = AgentLayer.threadURL(node: node.id) {
                                Link("Open thread in T3", destination: url)
                            }
                            ExpressButtons(brain:brain,node:node)
                            Picker("Reference",selection:$reference) {
                                Text("Choose a visible node").tag("")
                                ForEach(rows.filter { $0.id != node.id }) { target in
                                    Text(target.agent+" · "+String(target.raw_text.prefix(42))).tag(target.id)
                                }
                            }
                            Button("Link selected reference") {
                                do { try brain.store?.link(node.id,reference,"references");brain.tick(force:true);linkError="" }
                                catch { linkError=error.localizedDescription }
                            }.disabled(reference.isEmpty || reference==node.id)
                            if !linkError.isEmpty { Text(linkError).foregroundStyle(.red) }
                            let children = links.filter { $0.source == node.id }
                            if !children.isEmpty { Text("Connections").font(.headline) }
                            ForEach(children.indices,id:\.self) { index in
                                let edge = children[index]
                                let target=rows.first { $0.id==edge.target }
                                let label=target.map {
                                    edge.kind=="contains" ? String($0.raw_text.split(separator:"\n").first ?? Substring($0.agent)) : $0.agent
                                } ?? edge.target
                                Button(edge.kind+" · "+label) { selected=edge.target }
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
                    }.frame(minWidth:220,idealWidth:270)
                }
            }
            Text("\(rows.count) nodes shown").font(.caption).foregroundStyle(.secondary).padding(.leading,12)
        }.padding(.vertical,10)
            .onAppear { if let id=brain.graphSelection { selected=id } }
            .onChange(of:brain.graphSelection) { _,id in if let id { selected=id } }
            .task(id:[text, agent, project, status, String(days), String(brain.revision)]) {
                try? await Task.sleep(for:.milliseconds(180))
                guard !Task.isCancelled, let db = brain.store else { return }
                let since = days == 0 ? 0 : days == 1 ? Calendar.current.startOfDay(for:Date()).timeIntervalSince1970 :
                    Date().addingTimeInterval(-Double(days)*86400).timeIntervalSince1970
                rows = (try? db.nodes(search:text,agent:agent,project:project,status:status,since:since)) ?? []
                links = (try? db.edges(for:rows)) ?? []
            }
    }
}

struct ExpressButtons: View {
    @ObservedObject var brain: BrainModel
    let node: BrainNode
    var body: some View {
        HStack {
            Button("Turn into idea") { express("Turn this material into a clear, actionable idea.") }
            Button("Fix creatively") { express("Propose and explain a creative way to fix the problem described here.") }
        }.disabled(brain.active || node.raw_text.isEmpty)
    }

    private func express(_ prompt: String) {
        brain.send(prompt + "\n\nSource material:\n" + String(node.raw_text.prefix(7000)), agents: [],
                   noise: 0, experiment: false, parent: node.id)
    }
}

struct GraphWeb: NSViewRepresentable {
    let nodes: [BrainNode]
    let edges: [BrainEdge]
    let select: (String) -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var selection: (String) -> Void
        var pending: Data?
        var shown: Data?
        var ready = false
        init(_ selection: @escaping (String)->Void) { self.selection = selection }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if let id = message.body as? String { selection(id) }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            update(webView)
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
            decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
        }
        func update(_ web: WKWebView) {
            guard ready, let pending, pending != shown,
                  let object = try? JSONSerialization.jsonObject(with: pending) else { return }
            shown = pending
            web.callAsyncJavaScript("window.updateGraph(graph)", arguments:["graph":object], in:nil, in:.page, completionHandler: nil)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(select) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator,name:"selectNode")
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = context.coordinator
        if let page = HubResources.bundle.url(forResource:"graph",withExtension:"html") {
            view.loadFileURL(page,allowingReadAccessTo:page.deletingLastPathComponent())
        }
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.selection = select
        struct GraphNode: Encodable { let id: String; let agent: String; let type: String; let status: String; let label: String }
        struct GraphData: Encodable { let nodes: [GraphNode]; let edges: [BrainEdge] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        context.coordinator.pending = try? encoder.encode(GraphData(nodes:nodes.map {
            GraphNode(id:$0.id,agent:$0.agent,type:$0.type,status:$0.status,label:(["folder","bundle","module"].contains($0.type) || $0.id.hasPrefix("seat:")) ? String($0.raw_text.split(separator:"\n").first ?? "") : $0.agent)
        },edges:edges))
        context.coordinator.update(view)
    }
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName:"selectNode")
    }
}

struct ExperimentsView: View {
    @ObservedObject var brain: BrainModel
    @State private var message = ""
    var body: some View {
        Page("Crow experiments") {
            let rows = (try? brain.store?.query("SELECT * FROM experiments ORDER BY created_at")) ?? []
            let groups = Dictionary(grouping:rows) { ($0["agent"] ?? "")+" · "+($0["codec"] ?? "") }
            ForEach(groups.keys.sorted(),id:\.self) { key in
                let runs = groups[key] ?? []
                let passed = runs.filter { $0["passed"] == "1" }.count
                let completed = runs.filter { $0["passed"] != nil }.count
                let savings = runs.reduce(0) { count,row in count + (Int(row["raw_tokens"] ?? "") ?? 0) - (Int(row["sent_tokens"] ?? "") ?? 0) }
                LabeledContent(key,value:"\(runs.count) runs · \(passed)/\(completed) passed · \(savings) estimated tokens saved")
            }
            Chart(Array(rows.enumerated()),id:\.offset) { _, row in
                if let time = Double(row["created_at"] ?? ""), let raw = Int(row["raw_tokens"] ?? ""), let sent = Int(row["sent_tokens"] ?? "") {
                    PointMark(x:.value("Time",Date(timeIntervalSince1970:time)), y:.value("Estimated tokens saved",raw-sent))
                        .foregroundStyle(by:.value("Codec",row["codec"] ?? ""))
                }
            }.frame(height:170)
            Button("Export CSV…") { export(rows) }.disabled(rows.isEmpty)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
        }
    }

    private func export(_ rows: [[String:String]]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "crow-experiments.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let keys = ["id","agent","codec","noise","raw_tokens","sent_tokens","acknowledged","passed","created_at"]
        let data = rows.map { row in keys.map { key in
            "\"" + (row[key] ?? "").replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }.joined(separator:",") }
        do { try ([keys.joined(separator:",")] + data).joined(separator:"\n").write(to:url,atomically:true,encoding:.utf8); message = "CSV saved." }
        catch { message = error.localizedDescription }
    }
}

struct UsageView: View {
    @ObservedObject var brain: BrainModel
    @State private var status = ""

    var body: some View {
        Page("Credits") {
            ForEach(brain.credits) { row in
                VStack(alignment:.leading,spacing:3) {
                    LabeledContent(row.id,value:"\(row.tokens.formatted()) tokens · \(row.label)")
                    if let remaining = row.remaining { ProgressView(value:remaining) }
                    Text(detail(row)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Button("Refresh provider usage",action:refresh)
            Text(status)
        }
    }

    private func detail(_ row:CreditRow) -> String {
        var items: [String] = []
        if let hourly=row.hourly { items.append(hourly.formatted()+" tokens in the last hour") }
        else { items.append("Hourly use unavailable") }
        if let hours=row.hours { items.append("runs out in "+hours.formatted(.number.precision(.fractionLength(1)))+" h at this rate") }
        if let reset=row.reset { items.append("local budget resets "+reset.formatted(date:.omitted,time:.shortened)) }
        return items.joined(separator:" · ")
    }

    private func refresh() {
        guard let store=brain.store else { return }
        Task {
            do {
                let count=try await ProviderUsage.refresh(store)
                brain.tick(force:true)
                status=count==0 ? "No admin keys configured." : "Refreshed \(count) provider(s)."
            } catch { status=error.localizedDescription }
        }
    }
}
