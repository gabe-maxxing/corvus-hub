import Foundation

struct HubError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum HubPaths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static var root: URL {
        ProcessInfo.processInfo.environment["CORVUS_HUB_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".corvus", isDirectory: true)
    }
    static var modules: URL { root.appendingPathComponent("modules", isDirectory: true) }
    static var status: URL { root.appendingPathComponent("status", isDirectory: true) }
    static func expand(_ value: String, relativeTo base: URL) -> URL {
        if value == "~" { return home }
        if value.hasPrefix("~/") { return home.appendingPathComponent(String(value.dropFirst(2))) }
        if value.hasPrefix("/") { return URL(fileURLWithPath: value) }
        return base.appendingPathComponent(value)
    }

    static func write(_ source: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try source.write(to: url, atomically: true, encoding: .utf8)
    }
}

// V0.1 manifests use scalar TOML values and single-line arrays of strings.
struct Manifest {
    var sections: [String: [String: String]] = ["": [:]]

    init(_ source: String = "") throws {
        var section = ""
        for (index, line) in source.components(separatedBy: .newlines).enumerated() {
            var quoted = false
            var escaped = false
            let content = String(line.prefix { character in
                if escaped { escaped = false; return true }
                if quoted && character == "\\" { escaped = true; return true }
                if character == "\"" { quoted.toggle() }
                return quoted || character != "#"
            }).trimmingCharacters(in: .whitespaces)
            if content.isEmpty { continue }
            if content.hasPrefix("[") && content.hasSuffix("]") {
                section = String(content.dropFirst().dropLast())
                if sections[section] == nil { sections[section] = [:] }
                continue
            }
            guard !quoted, let equals = content.firstIndex(of: "=") else {
                throw HubError("Invalid manifest line \(index + 1)")
            }
            let key = content[..<equals].trimmingCharacters(in: .whitespaces)
            let value = content[content.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !value.isEmpty, sections[section]?[key] == nil else {
                throw HubError("Invalid or duplicate key on line \(index + 1)")
            }
            sections[section, default: [:]][key] = value
        }
    }

    static func literal<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }

    func read<T: Decodable>(_ type: T.Type, _ key: String, section: String = "") -> T? {
        guard let value = sections[section]?[key] else { return nil }
        return try? JSONDecoder().decode(type, from: Data(value.utf8))
    }

    mutating func set<T: Encodable>(_ key: String, _ value: T, section: String = "") {
        sections[section, default: [:]][key] = Self.literal(value)
    }

    var source: String {
        sections.keys.sorted().map { section in
            let values = sections[section] ?? [:]
            let header = section.isEmpty ? "" : "[\(section)]\n"
            return header + values.keys.sorted().map { "\($0) = \(values[$0]!)\n" }.joined()
        }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct Module: Identifiable {
    let id: String
    let folder: URL
    var manifest: Manifest

    var name: String { manifest.read(String.self, "name") ?? id }
    var version: String { manifest.read(String.self, "version") ?? "0.1.0" }
    var source: String { manifest.read(String.self, "source") ?? "" }
    var file: URL { folder.appendingPathComponent("module.toml") }
    var checkout: URL { folder.appendingPathComponent("checkout", isDirectory: true) }
    var config: URL? { manifest.read(String.self, "config").map { HubPaths.expand($0, relativeTo: folder) } }
    var keys: [String] {
        manifest.sections.keys.filter { $0.hasPrefix("settings.") }.map { String($0.dropFirst(9)) }.sorted()
    }

    func command(_ key: String) -> [String] { manifest.read([String].self, key) ?? [] }

    static func validID(_ value: String) -> Bool {
        value.range(of: #"^[a-z0-9][a-z0-9_-]{0,62}$"#, options: .regularExpression) != nil
    }
}

struct Theme {
    var font = "Menlo"
    var green = "#67ff9b"
    var amber = "#ffbc61"
    var position = "top"
    var nightfall = "corvus-remote"
    var hotkey = true
    var clickThrough = true

    init(_ manifest: Manifest) {
        font = manifest.read(String.self, "font", section: "theme") ?? font
        green = manifest.read(String.self, "green", section: "theme") ?? green
        amber = manifest.read(String.self, "amber", section: "theme") ?? amber
        position = manifest.read(String.self, "position", section: "hud") ?? position
        nightfall = manifest.read(String.self, "nightfall_host", section: "hud") ?? nightfall
        hotkey = manifest.read(Bool.self, "hotkey", section: "hud") ?? hotkey
        clickThrough = manifest.read(Bool.self, "click_through", section: "hud") ?? clickThrough
    }
}
