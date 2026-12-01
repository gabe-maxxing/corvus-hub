import AppKit
import Charts
import SwiftUI

struct BarPopover: View {
    @ObservedObject var bar: MenuBarController
    @ObservedObject var hub: Hub
    let item: BarItem
    var snapshot=false
    @State private var volume: Double?
    @State private var killConfirm: String?

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Label(item.title,systemImage:item.symbol).font(.headline)
            switch item {
            case .webcam: webcam
            case .battery: battery
            case .system: system
            case .harrie: wifi
            case .clock: clock
            case .control: control
            case .agents:
                if snapshot { agentRows }
                else { ScrollView { agentRows }.frame(minHeight:110,maxHeight:525) }
            }
            if !bar.message.isEmpty { Text(bar.message).font(.caption).foregroundStyle(.secondary) }
        }.padding(16).frame(width:item == .agents ? 475 : 340)
        .onAppear { if item == .control { volume=OutputVolume.get() } }

    }

    private var webcam: some View {
        VStack(alignment:.leading,spacing:8) {
            Text(bar.sensors.camera.map { $0 ? "Camera is in use" : "Camera is idle" } ?? "Camera status unavailable")
                .foregroundStyle(bar.sensors.camera==true ? Color.green : Color.secondary)
            Text("macOS Control Center identifies the app using the camera.").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var battery: some View {
        VStack(alignment:.leading,spacing:7) {
            LabeledContent("Charge",value:bar.sensors.battery.map {"\($0)%"} ?? "Unavailable")
            LabeledContent("State",value:bar.sensors.charging ? "Charging" : "Not charging")
            LabeledContent(bar.sensors.charging ? "Until full" : "Time left",
                           value:bar.sensors.minutes.map { "\($0/60) h \($0%60) min" } ?? "Calculating or unavailable")
            LabeledContent("Maximum capacity",value:bar.sensors.capacity.map {"\($0)% of design (estimate)"} ?? "Unavailable")
            LabeledContent("Cycles",value:bar.sensors.cycles.map(String.init) ?? "Unavailable")
        }
    }

    private var system: some View {
        VStack(alignment:.leading,spacing:8) {
            spark("CPU",\.cpu)
            spark("RAM",\.ram)
            spark("Disk",\.disk)
            if let last=hub.samples.last {
                Text(ByteCountFormatter.string(fromByteCount:last.free,countStyle:.decimal)+" available")
                    .foregroundStyle(last.free<15_000_000_000 ? Color.red : Color.secondary)
            }
            Divider()
            Text("Top processes · CPU% / RAM%").font(.caption.bold())
            ForEach(Array(bar.processes.enumerated()),id:\.offset) { _,line in
                Text(line).font(.system(.caption,design:.monospaced)).lineLimit(1)
            }
        }
    }

    private func spark(_ title:String,_ key:KeyPath<Metric,Double>) -> some View {
        VStack(alignment:.leading,spacing:2) {
            LabeledContent(title,value:hub.samples.last.map { $0[keyPath:key].formatted(.percent.precision(.fractionLength(0))) } ?? "—")
            Chart(hub.samples) { sample in
                LineMark(x:.value("Time",sample.id),y:.value(title,sample[keyPath:key]))
            }.chartYScale(domain:0...1).chartXAxis(.hidden).chartYAxis(.hidden).frame(height:28)
        }
    }

    private var wifi: some View {
        VStack(alignment:.leading,spacing:8) {
            HarrieBrand(compact: true)
            LabeledContent("Connection",value:bar.sensors.wifi ?? hub.network)
            LabeledContent("Signal",value:bar.sensors.rssi.map { "\($0) dBm" } ?? "Unavailable")
            LabeledContent("Wi-Fi watchdog",value:hub.harrieStatus)
            LabeledContent("IPv4 tunnel",value:bar.sensors.vpn ? "Detected" : "Undetected")
            LabeledContent("Nightfall SSH",value:hub.nightfall)
            Button("Reconnect to saved hotspot") { bar.reconnect() }.disabled(bar.reconnecting)
            Button("Open Harrie 0") { bar.open(.harrie) }
        }
    }

    private var clock: some View {
        VStack(alignment:.leading,spacing:8) {
            Text(bar.date.formatted(date:.complete,time:.shortened))
            Text(TimeZone.current.identifier).foregroundStyle(.secondary)
            Button("Clock format settings") { bar.open(.menuSettings) }
        }
    }

    private var control: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("Corvus Focus",selection:Binding(get:{CorvusFocus.current(bar.preferences.mode).rawValue},set:{bar.set("lock_in_mode",$0)})) {
                ForEach(CorvusFocus.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            Button("Open Corvus Focus") { bar.open(.focus) }
            let marker=HubPaths.root.appendingPathComponent("notify.off")
            Button(FileManager.default.fileExists(atPath:marker.path) ? "Keep notification kill switch on" : "Turn notification kill switch on") {
                do {
                    if !FileManager.default.fileExists(atPath:marker.path) { try HubPaths.write("",to:marker) }
                    bar.message="Notification kill switch is on."
                } catch { bar.message=error.localizedDescription }
            }
            if let whitney=hub.modules.first(where:{$0.id=="whitney"}) {
                Toggle("Whitney · keep awake",isOn:Binding(get:{
                    hub.states["whitney"]=="Running" || (hub.notices["Whitney"]?.hasPrefix("ON") == true)
                },set:{ hub.whitney($0 ? "start":"stop",module:whitney) })).disabled(hub.busy.contains(whitney.id))
            }
            if let presence=hub.modules.first(where:{$0.id=="presence"}) {
                Toggle("Presence preference",isOn:Binding(get:{hub.value(presence,key:"enabled")=="true"},set:{
                    do { try hub.set(presence,key:"enabled",literal:Manifest.literal($0)); bar.message="Presence preference saved." }
                    catch { bar.message=error.localizedDescription }
                }))
            }
            HStack {
                Button("Graph") { bar.open(.graph) }
                Button("Brief") { bar.open(.chat) }
                Button("Forge") { bar.open(.forge) }
                Button("Settings") { bar.open(.menuSettings) }
            }
            Divider()
            if let level=volume {
                Slider(value:Binding(get:{volume ?? level},set:{volume=$0;OutputVolume.set($0)}),in:0...1) { Text("Volume") }
            } else { Text("Hardware volume unavailable").foregroundStyle(.secondary) }
            HStack {
                Button("Brightness settings") { systemSettings("com.apple.Displays-Settings.extension") }
                Button("Focus / DND settings") { systemSettings("com.apple.Focus-Settings.extension") }
            }
            Button("Quit Corvus Hub") { NSApp.terminate(nil) }
        }
    }

    private var agentRows: some View {
            VStack(alignment:.leading,spacing:12) {
                if hub.agentSeats.isEmpty { Text("No running agents").foregroundStyle(.secondary) }
                ForEach(hub.agentSeats) { seat in
                    let stuck = bar.date.timeIntervalSince(seat.last) > Double(bar.preferences.staleMinutes*60)
                    VStack(alignment:.leading,spacing:4) {
                        HStack {
                            Circle().fill(stuck ? .red : persona(seat.agent)).frame(width:8,height:8)
                            Text(hub.brain.agentLayer.seats.first(where: { $0.id == seat.agent })?.name ?? seat.agent.capitalized).bold()
                            Spacer()
                            Text(seat.eta ?? seat.etaSeconds.map { "~\(Int($0/60)) min left" } ?? "ETA unknown")
                            if stuck { Text("Stuck").foregroundStyle(.red) }
                        }
                        Text(seat.task).lineLimit(2)
                        if let step=seat.step { Text(step).foregroundStyle(.secondary) }
                        if let progress=seat.progress {
                            HStack {
                                ProgressView(value:progress,total:100)
                                Text("\(Int(progress.rounded()))%").monospacedDigit()
                            }
                        }
                        Text(metrics(seat)).foregroundStyle(.secondary)
                        if let last=seat.bus { Text(last).lineLimit(2).foregroundStyle(.secondary) }
                        HStack {
                            Button("Graph") { hub.brain.graphSelection=seat.node; bar.open(.graph) }.disabled(seat.node==nil)
                            if let remote = seat.t3Thread {
                                if let url = AgentLayer.threadURL(node: remote) {
                                    Link("Replay in T3", destination: url)
                                }
                            } else {
                                Button("Replay") { hub.brain.draft=seat.task; bar.open(.chat) }
                                Button(hub.brain.controls[seat.id]?.paused == true ? "Resume" : "Pause") {
                                    hub.brain.controls[seat.id]?.togglePause()
                                }.disabled(hub.brain.controls[seat.id]?.canSignal != true)
                                if killConfirm==seat.id {
                                    Button("Stop this run",role:.destructive) {
                                        hub.brain.controls[seat.id]?.interrupt()
                                        killConfirm=nil
                                    }.disabled(hub.brain.controls[seat.id]?.canSignal != true)
                                    Button("Cancel") { killConfirm=nil }
                                } else {
                                    Button("Stop run…") { killConfirm=seat.id }.disabled(hub.brain.controls[seat.id]?.canSignal != true)
                                }
                            }
                        }
                    }
                    Divider()
                }
                ForEach(hub.brain.credits) { row in
                    LabeledContent(row.id.capitalized,value:row.remaining.map { $0.formatted(.percent.precision(.fractionLength(0)))+" left · "+row.label } ?? "\(row.tokens) tokens · "+row.label)
                }
            }.font(.caption)
    }

    private func persona(_ agent:String) -> Color {
        switch agent.lowercased() {
        case "codex": return .green
        case "claude": return .orange
        case "grok": return .blue
        case "deepseek": return .purple
        default:return .teal
        }
    }

    private func metrics(_ seat:AgentSeat) -> String {
        var fields:[String]=[]
        if let started=seat.started { fields.append("\(Int(max(0,bar.date.timeIntervalSince(started))/60)) min running") }
        if let tokens=seat.tokensPerMinute { fields.append("\(tokens.formatted()) tok/min") }
        if let cost=seat.cost { fields.append(cost.formatted(.currency(code:"USD"))) }
        if let credit=seat.credit { fields.append("Credits "+credit) }
        return fields.isEmpty ? "No runtime telemetry" : fields.joined(separator:" · ")
    }

    private func systemSettings(_ pane:String) {
        if let url=URL(string:"x-apple.systempreferences:"+pane) { NSWorkspace.shared.open(url) }
    }
}

struct MenuSettingsView: View {
    @ObservedObject var bar: MenuBarController
    @State private var dateFormat=""
    var body: some View {
        Page("Menu bar settings") {
            ForEach(bar.preferences.order) { item in
                HStack {
                    Toggle(item.title,isOn:Binding(get:{!bar.preferences.hidden.contains(item)},set:{ visible in
                        var hidden=bar.preferences.hidden
                        if visible { hidden.remove(item) } else { hidden.insert(item) }
                        bar.set("hidden",hidden.map(\.rawValue).sorted())
                    }))
                    Spacer()
                    Button { move(item,-1) } label: { Image(systemName:"arrow.up") }.help("Move left")
                    Button { move(item,1) } label: { Image(systemName:"arrow.down") }.help("Move right")
                }
            }
            Toggle("Show experimental Hide Others divider",isOn:Binding(get:{bar.preferences.hideOthers},set:{bar.set("hide_others_section",$0)}))
            Toggle("Show credits next to Agents",isOn:Binding(get:{bar.preferences.showCredits},set:{bar.set("credits_inline",$0)}))
            Toggle("Use pixel icons",isOn:Binding(get:{bar.preferences.pixelIcons},set:{bar.set("pixel_icons",$0)}))
            HStack {
                TextField("Clock format",text:$dateFormat).textFieldStyle(.roundedBorder)
                Button("Save clock format") { bar.set("clock_format",dateFormat) }.disabled(dateFormat.isEmpty || dateFormat.count>80)
            }
            if !bar.message.isEmpty { Text(bar.message).foregroundStyle(.secondary) }
        }.onAppear { dateFormat=bar.preferences.format }
    }

    private func move(_ item:BarItem,_ direction:Int) {
        var order=bar.preferences.order
        guard let i=order.firstIndex(of:item),order.indices.contains(i+direction) else { return }
        order.swapAt(i,i+direction)
        bar.set("order",order.map(\.rawValue))
    }
}

struct MenuSetupView: View {
    var body: some View {
        Page("Menu bar setup") {
            Text("Open System Settings → Menu Bar on newer macOS. On earlier versions, open Control Center in System Settings.")
            Text("Hide Wi-Fi, Battery and Spotlight where macOS offers a visibility setting. Open Clock Options and choose Analog.")
            Text("Close or hide third-party items using their own app settings. The optional Corvus divider collapses the contiguous section to its left. Drag the divider and items with Command held to arrange that section.")
            Button("Open System Settings") {
                if let url=URL(string:"x-apple.systempreferences:com.apple.controlcenter") { NSWorkspace.shared.open(url) }
            }
        }
    }
}
