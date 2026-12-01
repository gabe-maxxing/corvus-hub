import Foundation
import SwiftUI

struct StatsSnapshot: Equatable {
    var cpu: Double?
    var gpu: Double?
    var ram: Double?
    var disk: Double?
    var up: Int?
    var down: Int?

    static var folder: URL { HubPaths.root.appendingPathComponent("stats",isDirectory:true) }

    static func read() -> Self {
        func sample(_ name: String,_ kind: String) -> [String:Any]? {
            let path=folder.appendingPathComponent(name+".json")
            guard let size=try? path.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=128_000,
                  let data=try? Data(contentsOf:path),
                  let json=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                  [name,kind].contains(json["kind"] as? String ?? ""),let timestamp=json["sampled_at"] as? Double,
                  abs(Date().timeIntervalSince1970-timestamp)<30 else { return nil }
            return json["sample"] as? [String:Any]
        }
        let bandwidth=sample("network","Network@UsageReader")?["bandwidth"] as? [String:Any]
        let ram=sample("ram","RAM@UsageReader")
        let disks=sample("disk","Disk@CapacityReader")?["array"] as? [[String:Any]] ?? []
        let disk=disks.first { $0["root"] as? Bool == true }
        let gpu=sample("gpu","GPU@InfoReader")?["list"] as? [[String:Any]] ?? []
        func ratio(_ value: Any?) -> Double? {
            guard let value=value as? Double, value.isFinite,(0...1).contains(value) else { return nil }
            return value
        }
        func usage(_ total:Any?,_ free:Any?) -> Double? {
            guard let total=total as? Double,total>0,let free=free as? Double else { return nil }
            return ratio(1-free/total)
        }
        return Self(cpu:ratio(sample("cpu","CPU@LoadReader")?["totalUsage"]),
                    gpu:gpu.filter { $0["state"] as? Bool != false }.compactMap { ratio($0["utilization"]) }.max(),
                    ram:usage(ram?["total"],ram?["free"]),disk:usage(disk?["size"],disk?["free"]),
                    up:bandwidth?["upload"] as? Int,down:bandwidth?["download"] as? Int)
    }
}

struct StatsView: View {
    @ObservedObject var hub: Hub
    var body: some View {
        Page("Corvus Stats") {
            if let repo=URL(string:"https://github.com/gabe-maxxing/corvus-stats") { Link("Stats fork",destination:repo) }
            Text("Start a local exporter build through the Stats module. The HUD uses fresh Stats samples when available.")
            LabeledContent("GPU",value:hub.stats.gpu.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "No Stats sample")
            LabeledContent("Network",value:hub.stats.down.map { "↓ \($0.formatted()) B · ↑ \((hub.stats.up ?? 0).formatted()) B" } ?? "No Stats sample")
            GroupBox("Custom widgets") { Text("Coming soon").foregroundStyle(.secondary) }
        }
    }
}
