import AppKit
import ImageIO
import SwiftUI

struct PixelSprite: Codable {
    static let side=32
    var frames:[[String]] = [Array(repeating:"",count:side*side)]

    static func stamp(_ pattern: [String], color: String) -> Self {
        var sprite = Self()
        let width = pattern.map(\.count).max() ?? 0
        let scale = 2
        let left = (side - width * scale) / 2
        let top = (side - pattern.count * scale) / 2
        for (row, line) in pattern.enumerated() {
            for (column, pixel) in line.enumerated() where pixel == "#" {
                for dy in 0..<scale {
                    for dx in 0..<scale {
                        let x = left + column * scale + dx
                        let y = top + row * scale + dy
                        if (0..<side).contains(x), (0..<side).contains(y) {
                            sprite.frames[0][y * side + x] = color
                        }
                    }
                }
            }
        }
        return sprite
    }
}

enum CourtArt {
    static let names = ["corvus", "cubie", "daemon", "diogenes", "gargoyle", "harrie", "herald", "hex", "hoot",
                        "jester", "moth", "pip", "rook", "squawk", "whitney", "wisp"]

    private static let portraits = Dictionary(uniqueKeysWithValues: names.compactMap { name -> (String, NSImage)? in
        guard let url = HubResources.bundle.url(forResource: "court-" + name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        return (name, image)
    })

    static func image(_ name: String) -> NSImage? {
        portraits[name == "crow" ? "corvus" : name]
    }
}

enum SpriteFiles {
    static var folder:URL { HubPaths.root.appendingPathComponent("sprites",isDirectory:true) }

    static func url(_ file:String) -> URL? {
        guard file.range(of:#"^[A-Za-z0-9][A-Za-z0-9_.-]{0,90}$"#,options:.regularExpression) != nil,
              [".png",".gif",".sprite.json"].contains(where:{file.lowercased().hasSuffix($0)}) else { return nil }
        return folder.appendingPathComponent(file)
    }

    static func image(_ icon:String,frame:Int=0) -> NSImage? {
        let path:URL
        if icon.hasPrefix("sprite:") {
            guard let file=url(String(icon.dropFirst(7))) else { return nil }
            path=file
        } else if icon.hasPrefix("court:") {
            return CourtArt.image(String(icon.dropFirst(6)))
        } else { return nil }
        guard let values=try? path.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              values.isRegularFile==true,values.isSymbolicLink != true,(values.fileSize ?? Int.max)<=2_000_000 else { return nil }
        if path.lastPathComponent.hasSuffix(".sprite.json"),
           let data=try? Data(contentsOf:path),let sprite=try? JSONDecoder().decode(PixelSprite.self,from:data),
           !sprite.frames.isEmpty,sprite.frames.count<=16 {
            let pixels=sprite.frames[frame%sprite.frames.count]
            guard pixels.count==1024 else { return nil }
            return NSImage(size:NSSize(width:32,height:32),flipped:false) { _ in
                for (i,pixel) in pixels.enumerated() {
                    guard let color=hex(pixel) else { continue }
                    color.setFill()
                    NSBezierPath(rect:NSRect(x:i%32,y:31-i/32,width:1,height:1)).fill()
                }
                return true
            }
        }
        guard let data=try? Data(contentsOf:path),let source=imageSource(data) else { return nil }
        let count=CGImageSourceGetCount(source)
        let index=frame%count
        guard let image=CGImageSourceCreateImageAtIndex(source,index,nil) else { return nil }
        return NSImage(cgImage:image,size:NSSize(width:image.width,height:image.height))
    }

    private static func imageSource(_ data:Data) -> CGImageSource? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              (1...120).contains(CGImageSourceGetCount(source)) else { return nil }
        for index in 0..<CGImageSourceGetCount(source) {
            guard let props=CGImageSourceCopyPropertiesAtIndex(source,index,nil) as? [CFString:Any],
                  let width=props[kCGImagePropertyPixelWidth] as? Int,
                  let height=props[kCGImagePropertyPixelHeight] as? Int,
                  (1...1024).contains(width),(1...1024).contains(height) else { return nil }
        }
        return source
    }

    static func hex(_ value:String) -> NSColor? {
        guard value.count==7,value.first=="#",let rgb=UInt32(value.dropFirst(),radix:16) else { return nil }
        return NSColor(srgbRed:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255,alpha:1)
    }

    static func snapshot() -> [String:Data] {
        let files=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])) ?? []
        var result:[String:Data]=[:]
        var total=0
        for path in files.sorted(by:{$0.lastPathComponent<$1.lastPathComponent}) {
            guard url(path.lastPathComponent) != nil,let values=try? path.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
                  values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size<=2_000_000,
                  total+size<=5_000_000,let data=try? Data(contentsOf:path) else { continue }
            result[path.lastPathComponent]=data
            total+=size
        }
        return result
    }

    static func validate(_ entries:[String:Data]) throws {
        guard entries.values.reduce(0,{$0+$1.count})<=5_000_000,
              entries.allSatisfy({ url($0.key) != nil && $0.value.count<=2_000_000 }) else {
            throw HubError("Invalid or oversized sprite snapshot.")
        }
    }

    static func restore(_ entries:[String:Data]) throws {
        try validate(entries)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var written:[(URL,Data?)]=[]
        do {
            for (file,data) in entries {
                guard let target=url(file) else { throw HubError("Invalid sprite name.") }
                let exists=FileManager.default.fileExists(atPath:target.path)
                let old:Data?
                if exists {
                    let info=try target.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
                    guard info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? Int.max)<=2_000_000 else {
                        throw HubError("A sprite destination is not a regular, bounded file.")
                    }
                    old=try Data(contentsOf:target)
                } else { old=nil }
                try data.write(to:target,options:.atomic)
                written.append((target,old))
            }
        } catch {
            for (target,old) in written.reversed() {
                if let old { try? old.write(to:target,options:.atomic) }
                else { try? FileManager.default.removeItem(at:target) }
            }
            throw error
        }
    }

    static func importImage() throws -> String? {
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.png,.gif]
        guard panel.runModal() == .OK,let source=panel.url else { return nil }
        guard let size=try source.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=2_000_000,
              let data=try? Data(contentsOf:source),imageSource(data) != nil else { throw HubError("Choose a valid PNG or GIF under 2 MB.") }
        let name=UUID().uuidString.lowercased()+"."+source.pathExtension.lowercased()
        try restore([name:data])
        return "sprite:"+name
    }
}

struct CollectionIcon: View {
    let code:String
    let fallback:String
    var size:CGFloat=16
    var body: some View {
        let icon = code.isEmpty ? fallback : code
        if icon.hasPrefix("emoji:") {
            Text(icon.dropFirst(6)).font(.system(size:size))
        } else if icon.hasPrefix("court:") {
            if let image = SpriteFiles.image(icon) {
                Image(nsImage: image).resizable().interpolation(.none).scaledToFit().frame(width:size,height:size)
            } else { Image(systemName: "person.crop.square") }
        } else if icon.hasPrefix("sprite:") {
            TimelineView(.periodic(from:.now,by:0.25)) { context in
                let frame=Int(context.date.timeIntervalSince1970*4)
                if let image=SpriteFiles.image(icon,frame:frame) {
                    Image(nsImage:image).resizable().interpolation(.none).scaledToFit().frame(width:size,height:size)
                } else { Image(systemName: "photo") }
            }
        } else {
            Image(systemName:icon.hasPrefix("sf:") ? String(icon.dropFirst(3)) : fallback)
        }
    }
}

struct SpriteEditor: View {
    @State private var document=PixelSprite()
    @State private var frame=0
    @State private var name=""
    @State private var color=Color.green
    @State private var eraser=false
    @State private var message=""
    @State private var previous: PixelSprite?
    @State private var drawing = false

    var body: some View {
        Page("Sprite editor") {
            HStack {
                Menu("Start from template") {
                    Button("Crow") { template(["....##.....", "...####....", "...######..", "##.####....", ".#####.....", "..###......", "...#......."]) }
                    Button("Star") { template(["....#....", "....#....", "...###...", "#########", "..#####..", "..#...#.."]) }
                    Button("Blank") { replace(with: PixelSprite()) }
                }
                Button("Undo") {
                    if let previous { document = previous; frame = min(frame, previous.frames.count - 1); self.previous = nil }
                }.disabled(previous == nil)
            }
            Canvas { context,size in
                let step=size.width/32
                for i in 0..<1024 {
                    let rect=CGRect(x:Double(i%32)*step,y:Double(i/32)*step,width:step,height:step)
                    let base=(i+i/32)%2==0 ? Color.gray.opacity(0.25) : Color.gray.opacity(0.12)
                    let fill=SpriteFiles.hex(document.frames[frame][i]).map { Color(nsColor:$0) } ?? base
                    context.fill(Path(rect),with:.color(fill))
                    context.stroke(Path(rect),with:.color(.white.opacity(0.10)),lineWidth:0.4)
                }
            }.frame(width:320,height:320).gesture(DragGesture(minimumDistance:0).onChanged {
                let x=Int($0.location.x/10),y=Int($0.location.y/10)
                guard (0..<32).contains(x),(0..<32).contains(y) else { return }
                if !drawing { previous = document; drawing = true }
                document.frames[frame][y*32+x]=eraser ? "" : colorHex(color)
            }.onEnded { _ in drawing = false })
            HStack {
                ColorPicker("Brush",selection:$color,supportsOpacity:false)
                Toggle("Eraser",isOn:$eraser)
                Picker("Frame",selection:$frame) {
                    ForEach(document.frames.indices,id:\.self) { Text(String($0+1)).tag($0) }
                }
                Button("Duplicate frame") {
                    previous = document
                    document.frames.append(document.frames[frame]);frame=document.frames.count-1
                }.disabled(document.frames.count>=16)
                Button("Remove frame") {
                    previous = document
                    document.frames.remove(at:frame);frame=max(0,frame-1)
                }.disabled(document.frames.count<=1)
            }
            HStack {
                TextField("Sprite name",text:$name)
                Button("Load") { load() }.disabled(!Module.validID(name))
                Button("Save sprite") { save() }.disabled(!Module.validID(name))
            }
            Text(message).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func template(_ rows: [String]) {
        replace(with: PixelSprite.stamp(rows, color: colorHex(color)))
    }

    private func replace(with sprite: PixelSprite) {
        previous = document
        frame = 0
        document = sprite
    }

    private func load() {
        do {
            guard let url=SpriteFiles.url(name+".sprite.json") else { return }
            let sprite=try JSONDecoder().decode(PixelSprite.self,from:Data(contentsOf:url))
            guard (1...16).contains(sprite.frames.count),sprite.frames.allSatisfy({$0.count==1024}) else { throw HubError("Invalid sprite dimensions.") }
            replace(with: sprite)
            message="Loaded "+name
        } catch { message=error.localizedDescription }
    }

    private func save() {
        do {
            let file=name+".sprite.json"
            try SpriteFiles.restore([file:try JSONEncoder().encode(document)])
            message="Saved as sprite:"+file
        } catch { message=error.localizedDescription }
    }
}

func colorHex(_ color:Color) -> String {
    guard let rgb=NSColor(color).usingColorSpace(.sRGB) else { return "#000000" }
    return String(format:"#%02X%02X%02X",Int(rgb.redComponent*255),Int(rgb.greenComponent*255),Int(rgb.blueComponent*255))
}
