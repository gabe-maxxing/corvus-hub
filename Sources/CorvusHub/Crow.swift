import Foundation

enum Crow {
    private static let common = [
        "Please review the following", "Return only the final answer", "acceptance criteria",
        "implementation", "repository", "configuration", "requirements", "test cases",
        "in the following", "Do not modify", "Summarize the result", "provide a concise",
        "code changes", "without changing", "error handling", "source files"
    ]
    private static let dialects: [String: [String]] = [
        "codex": ["Swift package", "run the tests", "working tree", "minimal patch"],
        "claude": ["review the diff", "report findings", "edge cases", "release blocker"],
        "grok": ["challenge assumptions", "verify sources"],
        "deepseek": ["explain reasoning", "check invariants"]
    ]
    static func tokens(_ text: String) -> Int { (text.utf8.count + 3) / 4 }

    static func encode(_ text: String, agent: String) -> String {
        let terms = common + (dialects[agent.lowercased()] ?? [])
        var out = ""
        var rest = text[...]
        while !rest.isEmpty {
            if let index = terms.indices.first(where: { rest.hasPrefix(terms[$0]) }) {
                out += "~" + String(UnicodeScalar(65 + index)!)
                rest = rest.dropFirst(terms[index].count)
            } else {
                let char = rest.removeFirst()
                out += char == "~" ? "~~" : String(char)
            }
        }
        return out
    }

    static func decode(_ text: String, agent: String) -> String {
        let terms = common + (dialects[agent.lowercased()] ?? [])
        var rest = text[...]
        var out = ""
        while !rest.isEmpty {
            let char = rest.removeFirst()
            guard char == "~", let next = rest.first else { out.append(char); continue }
            if next == "~" { rest.removeFirst(); out.append("~"); continue }
            if let ascii = next.asciiValue, ascii >= 65, Int(ascii - 65) < terms.count {
                rest.removeFirst()
                out += terms[Int(ascii - 65)]
            } else { out.append(char) }
        }
        return out
    }

    static func withNoise(_ text: String, rate: Int) -> String {
        var chars = Array(text)
        for index in chars.indices.shuffled().prefix(chars.count * min(max(rate, 0), 90) / 100) {
            chars[index] = chars[index] == "?" ? "!" : "?"
        }
        return String(chars)
    }
}
