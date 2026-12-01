import AppKit
import Charts
import SwiftUI

enum BarItem: String, CaseIterable, Identifiable {
    case webcam, battery, system, harrie, clock, control, agents
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "CPU · RAM · Disk"
        case .harrie: return "Harrie 0 Wi-Fi"
        case .control: return "Corvus Control"
        default: return rawValue.capitalized
        }
    }

    var symbol: String {
        switch self {
        case .webcam: return "video"
        case .battery: return "battery.75percent"
        case .system: return "gauge.with.dots.needle.67percent"
        case .harrie: return "wifi"
        case .clock: return "clock"
        case .control: return "command.circle"
        case .agents: return "person.2"
        }
    }
}

struct BarSettings {
    var order: [BarItem]
    var hidden: Set<BarItem>
    var format: String
    var mode: String
    var staleMinutes: Int
    var hideOthers: Bool
    var showCredits: Bool
    var icons: [BarItem: String]
    var pixelIcons: Bool

    init(_ raw: String) {
        let config = try? Manifest(raw)
        func read<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            config?.read(type,key,section:"menu_bar")
        }
        let requested = (read([String].self,"order") ?? []).compactMap(BarItem.init(rawValue:))
        var seen = Set<BarItem>()
        order = (requested+BarItem.allCases).filter { seen.insert($0).inserted }
        hidden = Set((read([String].self,"hidden") ?? []).compactMap(BarItem.init(rawValue:)))
        format = String((read(String.self,"clock_format") ?? "EEE d MMM HH:mm").prefix(80))
        mode = read(String.self,"lock_in_mode") ?? "Open"
        staleMinutes = min(1440,max(1,read(Int.self,"stuck_minutes") ?? 5))
        hideOthers = read(Bool.self,"hide_others_section") ?? false
        showCredits = read(Bool.self,"credits_inline") ?? false
        pixelIcons = read(Bool.self,"pixel_icons") ?? true
        icons = Dictionary(uniqueKeysWithValues:BarItem.allCases.compactMap { item in
            read(String.self,item.rawValue+"_symbol").map { (item,$0) }
        })
    }
}

@MainActor
final class MenuBarController: NSObject, ObservableObject {
    unowned let hub: Hub
    @Published var sensors = MenuSensors()
    @Published var processes: [String] = []
    @Published var date = Date()
    @Published var preferences = BarSettings("")
    @Published var message = ""
    @Published var reconnecting = false
    private var styledOrder:[BarItem]=[]
    private var folderItems:[String:NSStatusItem]=[:]
    private var items: [BarItem:NSStatusItem] = [:]
    private var chevron: NSStatusItem?
    private var spacer: NSStatusItem?
    private var collapsed = false
    private var timer: Timer?
    private var lastSensorRead = Date.distantPast
    private let popover = NSPopover()
    private var showing: BarItem?
    private var formatter = DateFormatter()

    init(hub: Hub) {
        self.hub = hub
        super.init()
        popover.behavior = .transient
    }

    func start() {
        configure()
        timer = Timer.scheduledTimer(withTimeInterval: 1,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    func configure() {
        let next = BarSettings(hub.themeText)
        let order=next.order.filter { !next.hidden.contains($0) && !hub.shelf.style("menu:"+$0.rawValue).hidden }.sorted {
            let l=hub.shelf.style("menu:"+$0.rawValue),r=hub.shelf.style("menu:"+$1.rawValue)
            if l.pinned != r.pinned { return l.pinned }
            if l.order != r.order { return l.order<r.order }
            return (next.order.firstIndex(of:$0) ?? 0)<(next.order.firstIndex(of:$1) ?? 0)
        }
        let rebuild = order != styledOrder || next.hideOthers != preferences.hideOthers
        preferences = next
        styledOrder=order
        formatter.locale = Locale(identifier:"en_GB")
        formatter.dateFormat = next.format.isEmpty ? "EEE d MMM HH:mm" : next.format
        if rebuild {
            popover.close()
            for item in items.values { NSStatusBar.system.removeStatusItem(item) }
            items.removeAll()
            if let chevron { NSStatusBar.system.removeStatusItem(chevron) }
            if let spacer { NSStatusBar.system.removeStatusItem(spacer) }
            chevron=nil; spacer=nil; collapsed=false
            for kind in styledOrder.reversed() {
                let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
                item.autosaveName = "gent.corvus.menu.\(styledOrder.firstIndex(of:kind) ?? 0)."+kind.rawValue
                item.isVisible=true
                item.button?.tag = BarItem.allCases.firstIndex(of:kind) ?? 0
                item.button?.target = self
                item.button?.action = #selector(click(_:))
                items[kind]=item
            }
            if next.hideOthers {
                let toggle=NSStatusBar.system.statusItem(withLength:24)
                toggle.button?.target=self
                toggle.button?.action=#selector(toggleOthers)
                toggle.button?.toolTip="Collapse items to the left of the divider"
                toggle.autosaveName="gent.corvus.menu.chevron"
                chevron=toggle
                let divider=NSStatusBar.system.statusItem(withLength:1)
                divider.autosaveName="gent.corvus.menu.divider"
                spacer=divider
                updateDivider()
            }
        }
        configureFolders()
        refresh()
    }

    private func configureFolders() {
        let folders=hub.shelf.folders.filter {$0.menuBar && !hub.shelf.style($0.reference).hidden}
        let ids=Set(folders.map(\.id))
        for id in Array(folderItems.keys) where !ids.contains(id) {
            if let item=folderItems.removeValue(forKey:id) { NSStatusBar.system.removeStatusItem(item) }
        }
        for folder in folders where folderItems[folder.id]==nil {
            let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            item.autosaveName="gent.corvus.folder."+folder.id
            item.button?.identifier=NSUserInterfaceItemIdentifier(folder.id)
            item.button?.target=self
            item.button?.action=#selector(openFolder(_:))
            folderItems[folder.id]=item
        }
    }

    @objc private func openFolder(_ sender:NSStatusBarButton) {
        guard let id=sender.identifier?.rawValue else { return }
        hub.shelf.open("folder:"+id)
    }

    private func refresh() {
        date=Date()
        for folder in hub.shelf.folders where folderItems[folder.id] != nil {
            guard let button=folderItems[folder.id]?.button else { continue }
            let style=hub.shelf.style(folder.reference)
            let fallback=folder.bundle ? "square.stack.3d.up" : "folder"
            let symbol=style.icon.hasPrefix("sf:") ? String(style.icon.dropFirst(3)) : fallback
            let name=style.name.isEmpty ? folder.name : style.name
            let badge=style.icon.hasPrefix("emoji:") ? String(style.icon.dropFirst(6))+" " : ""
            if let sprite=SpriteFiles.image(style.icon,frame:Int(date.timeIntervalSince1970*4)) {
                button.image=menuIcon(sprite)
            } else { button.image=badge.isEmpty ? NSImage(systemSymbolName:symbol,accessibilityDescription:name) : nil }
            button.imagePosition = .imageLeading
            button.title=badge+name
            button.toolTip=style.detail.isEmpty ? name : style.detail
        }
        if date.timeIntervalSince(lastSensorRead)>=3 {
            sensors=MenuSensors.read()
            lastSensorRead=date
        }
        for (kind,item) in items {
            guard let button=item.button else { continue }
            let defaultSymbol: String
            var title = ""
            var tint: NSColor?
            switch kind {
            case .webcam:
                defaultSymbol = sensors.camera == true ? "video.fill" : "video.slash"
                if sensors.camera == true { tint = .systemGreen }
            case .battery:
                defaultSymbol = sensors.charging ? "battery.100percent.bolt" : kind.symbol
                title=sensors.battery.map { "\($0)%" } ?? "—"
                if let min=sensors.minutes { title += " \(min/60):"+String(format:"%02d",min%60) }
            case .system:
                defaultSymbol = kind.symbol
                if let sample=hub.samples.last {
                    title="\(pct(sample.cpu)) · \(pct(sample.ram)) · \(Int(sample.free/1_000_000_000)) GB"
                    if sample.free < 15_000_000_000 { tint = .systemRed }
                }
            case .harrie:
                defaultSymbol = hub.network == "Offline" ? "wifi.slash" : "wifi"
                title = hub.harrieStatus == "On hotspot" ? "Hotspot" : ""
            case .clock:
                defaultSymbol = kind.symbol
                title = formatter.string(from:date)
            case .control: defaultSymbol = kind.symbol
            case .agents:
                defaultSymbol = kind.symbol
                title=String(hub.agentSeats.count)
                if preferences.showCredits {
                    for (id,initial) in [("claude","C"),("codex","X")] {
                        if let value=hub.brain.credits.first(where: { $0.id==id })?.remaining {
                            title += " · "+initial+" "+pct(value)
                        }
                    }
                }
            }
            let style=hub.shelf.style("menu:"+kind.rawValue)
            if !style.name.isEmpty { title=style.name+(title.isEmpty ? "" : " "+title) }
            let override=style.icon.hasPrefix("sf:") ? String(style.icon.dropFirst(3)) : preferences.icons[kind]
            let custom = override == nil && preferences.pixelIcons ? pixel(kind) : nil
            let sprite=SpriteFiles.image(style.icon,frame:Int(date.timeIntervalSince1970*4)).map(menuIcon)
            let emoji=style.icon.hasPrefix("emoji:")
            if emoji { title=String(style.icon.dropFirst(6))+(title.isEmpty ? "" : " "+title) }
            let showIcon = !emoji && (kind != .clock || override != nil || sprite != nil)
            button.image=showIcon ? sprite ?? custom ?? NSImage(systemSymbolName:override ?? defaultSymbol,accessibilityDescription:kind.title)
                ?? NSImage(systemSymbolName:kind.symbol,accessibilityDescription:kind.title) : nil
            button.imagePosition=title.isEmpty ? .imageOnly : .imageLeading
            button.title=title
            let paragraph = NSMutableAttributedString(string:title,attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium)])
            if let tint=SpriteFiles.hex(style.color) ?? tint { paragraph.addAttribute(.foregroundColor,value:tint,range:NSRange(location:0,length:paragraph.length)) }
            button.attributedTitle=paragraph
            button.contentTintColor=kind == .webcam ? tint : nil
            button.toolTip=style.detail.isEmpty ? kind.title : style.detail
            button.setAccessibilityLabel(kind.title+(title.isEmpty ? "" : " "+title))
        }
    }

    private func menuIcon(_ sprite:NSImage) -> NSImage {
        let image=NSImage(size:NSSize(width:16,height:16),flipped:false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .none
            sprite.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1)
            return true
        }
        image.isTemplate=sprite.isTemplate
        return image
    }

    func exportPreviews(to directory:URL) async throws {
        await sampleProcesses()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        func save<V:View>(_ view:V,name:String) throws {
            let hosting=NSHostingView(rootView:view.background(Color(nsColor:.windowBackgroundColor)).environment(\.colorScheme,.dark))
            let size=hosting.fittingSize
            hosting.frame=NSRect(origin:.zero,size:size)
            hosting.appearance=NSAppearance(named:.darkAqua)
            hosting.layoutSubtreeIfNeeded()
            guard let bitmap=hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds) else {
                throw HubError("Could not render "+name)
            }
            hosting.cacheDisplay(in:hosting.bounds,to:bitmap)
            guard let png=bitmap.representation(using:.png,properties:[:]) else { throw HubError("Could not encode "+name) }
            try png.write(to:directory.appendingPathComponent(name+".png"))
        }
        let strip=HStack(spacing:18) {
            ForEach(preferences.order.filter { !preferences.hidden.contains($0) }) { kind in
                if let button=self.items[kind]?.button {
                    HStack(spacing:4) {
                        if let icon=button.image { Image(nsImage:icon).renderingMode(.template) }
                        if !button.title.isEmpty { Text(button.title).monospacedDigit() }
                    }
                }
            }
        }.font(.system(size:13)).padding(12)
        try save(strip,name:"menu-bar")
        for kind in preferences.order {
            let content=BarPopover(bar:self,hub:hub,item:kind,snapshot:true)
            try save(content,name:kind.rawValue)
        }
    }

    private func pixel(_ item: BarItem) -> NSImage? {
        let rows: [String]
        switch item {
        case .harrie:
            rows=["1100000011","1110000111","1111111111","1101111011","1111111111","0111001110","0011111100","0001111000"]
        case .agents:
            rows=["0000111000","0001111111","0011111100","0111111000","1111110000","0011100000","0001100000","0010100000"]
        default: return nil
        }
        let image=NSImage(size:NSSize(width:15,height:12),flipped:false) { _ in
            NSColor.black.setFill()
            for (y,row) in rows.enumerated() {
                for (x,pixel) in row.enumerated() where pixel=="1" {
                    NSBezierPath(rect:NSRect(x:Double(x)*1.5,y:Double(rows.count-y-1)*1.5,width:1.5,height:1.5)).fill()
                }
            }
            return true
        }
        image.isTemplate=true
        image.accessibilityDescription=item.title
        return image
    }

    private func pct(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }

    @objc private func click(_ sender: NSStatusBarButton) {
        guard BarItem.allCases.indices.contains(sender.tag) else { return }
        let kind=BarItem.allCases[sender.tag]
        if popover.isShown && showing==kind { popover.close();return }
        if popover.isShown { popover.close() }
        showing=kind
        message=""
        popover.contentViewController=NSHostingController(rootView:BarPopover(bar:self,hub:hub,item:kind))
        popover.show(relativeTo:sender.bounds,of:sender,preferredEdge:.minY)
        if kind == .system { Task { await sampleProcesses() } }
        if kind == .control, let module=hub.modules.first(where:{$0.id=="whitney"}) {
            hub.whitney("status",module:module)
        }
    }

    private func sampleProcesses() async {
        let output=(try? await Commands.run(["/bin/ps","-Ao","pcpu=,pmem=,ucomm=","-r"],timeout:5)) ?? ""
        processes=output.split(separator:"\n").prefix(8).map { $0.trimmingCharacters(in:.whitespaces) }
    }

    @objc private func toggleOthers() {
        collapsed.toggle()
        updateDivider()
    }

    private func updateDivider() {
        spacer?.length=collapsed ? 10_000 : 1
        chevron?.button?.image=NSImage(systemSymbolName:collapsed ? "chevron.right" : "chevron.left",accessibilityDescription:"Other menu bar items")
    }

    func set<T:Encodable>(_ key: String,_ value:T) {
        do { try hub.updateBarSetting(key,value:value) }
        catch { message=error.localizedDescription }
    }

    func reconnect() {
        guard !reconnecting,let module=hub.modules.first(where:{$0.id=="harrie"}),
              let literal=hub.value(module,key:"ssid"),
              let ssid=try? JSONDecoder().decode(String.self,from:Data(literal.utf8)) else {
            message="Save an iPhone hotspot name in Harrie first."
            return
        }
        reconnecting=true
        Task {
            defer { reconnecting=false }
            do { try await HarrieWatch.reconnect(ssid); message="macOS accepted the join request." }
            catch { message="Could not join the saved hotspot. Check its availability and Wi-Fi permissions." }
        }
    }

    func open(_ page: HubPage) {
        popover.close()
        hub.requestPage(page)
    }
}
