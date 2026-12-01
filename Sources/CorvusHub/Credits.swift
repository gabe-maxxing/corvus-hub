import Foundation
import SwiftUI

struct CreditRow: Identifiable, Equatable {
    var id: String
    var tokens: Int
    var limit: Int?
    var hourly: Int?
    var reset: Date?
    var label: String
    var remaining: Double? { limit.map { (1 - Double(tokens) / Double($0)).clamped } }
    var hours: Double? {
        guard let limit, let hourly, hourly > 0 else { return nil }
        return Double(max(0,limit-tokens))/Double(hourly)
    }

    static func local(store: BrainStore, config: Manifest?) throws -> [Self] {
        let now = Date()
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: now)
        let reset = calendar.date(byAdding: .day, value: 1, to: day)
        var rows: [Self] = []
        let providers = ["claude","codex","grok","deepseek","free"]
        let seats = AgentLayer(config).seats.map(\.id).filter { !providers.contains($0) }
        for agent in providers + seats {
            let agents = agent == "claude" ? ["claude","hub"] : [agent,agent]
            let stats = try store.query("""
            SELECT coalesce(sum(tokens_in+tokens_out),0) AS total,
                   coalesce(sum(CASE WHEN created_at >= ? THEN tokens_in+tokens_out ELSE 0 END),0) AS hourly
            FROM nodes WHERE agent IN (?,?) AND created_at>=?
            """, [now.timeIntervalSince1970-3600,agents[0],agents[1],day.timeIntervalSince1970]).first ?? [:]
            let cap = config?.read(Int.self, agent+"_daily_tokens", section: "credits")
            rows.append(Self(id: agent,tokens: Int(stats["total"] ?? "") ?? 0,
                             limit: cap.flatMap { $0 > 0 ? $0 : nil },hourly: Int(stats["hourly"] ?? "") ?? 0,
                             reset: reset,label: "Local estimate"))
        }
        let snapshots = try store.query("SELECT * FROM usage_snapshots WHERE fetched_at>=?", [day.timeIntervalSince1970])
        for row in snapshots {
            guard let provider = row["provider"] else { continue }
            let cap = config?.read(Int.self, provider+"_daily_tokens", section: "credits")
            rows.append(Self(id:provider,tokens:Int(row["tokens"] ?? "") ?? 0,limit:cap.flatMap { $0 > 0 ? $0 : nil },
                             hourly:nil,reset:reset,label:"API reported"))
        }
        return rows
    }
}

private extension Double {
    var clamped: Double { min(1,max(0,self)) }
}

enum ProviderUsage {
    static func refresh(_ store: BrainStore) async throws -> Int {
        var refreshed=0
        let env = ProcessInfo.processInfo.environment
        let start = Calendar.current.startOfDay(for: Date())
        let iso = ISO8601DateFormatter()
        for (provider, keyName, base, query) in [
            ("anthropic_api","ANTHROPIC_ADMIN_KEY","https://api.anthropic.com/v1/organizations/usage_report/messages",
             ["starting_at":iso.string(from:start),"bucket_width":"1d","limit":"2"]),
            ("openai_api","OPENAI_ADMIN_KEY","https://api.openai.com/v1/organization/usage/completions",
             ["start_time":String(Int(start.timeIntervalSince1970)),"bucket_width":"1d","limit":"2"])
        ] {
            guard let key = env[keyName], !key.isEmpty else { continue }
            var upcoming: String?
            var total = 0
            for _ in 0..<20 {
                var url = URLComponents(string:base)!
                var items = query.map { URLQueryItem(name:$0.key,value:$0.value) }
                if let upcoming { items.append(URLQueryItem(name:"page",value:upcoming)) }
                url.queryItems = items
                var req = URLRequest(url:url.url!,timeoutInterval:15)
                if provider == "anthropic_api" {
                    req.setValue(key,forHTTPHeaderField:"x-api-key")
                    req.setValue("2023-06-01",forHTTPHeaderField:"anthropic-version")
                } else { req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization") }
                let (data,response) = try await URLSession.shared.data(for:req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let json = try JSONSerialization.jsonObject(with:data) as? [String:Any],
                      let buckets = json["data"] as? [[String:Any]] else {
                    throw HubError("Usage lookup failed for "+provider+".")
                }
                for bucket in buckets {
                    for row in bucket["results"] as? [[String:Any]] ?? [] {
                        let fields = provider == "anthropic_api" ?
                            ["uncached_input_tokens","cache_read_input_tokens","output_tokens"] : ["input_tokens","output_tokens"]
                        total += fields.reduce(0) { $0+(row[$1] as? Int ?? 0) }
                        total += (row["cache_creation"] as? [String:Int] ?? [:]).values.reduce(0,+)
                    }
                }
                upcoming = (json["next_page"] as? String)
                if json["has_more"] as? Bool != true {
                    upcoming = nil
                    break
                }
                guard upcoming != nil else { throw HubError("Usage response omitted its next page.") }
            }
            guard upcoming == nil else { throw HubError("Usage response exceeded the page limit.") }
            try store.run("INSERT OR REPLACE INTO usage_snapshots VALUES(?,?,?)",[provider,total,Date().timeIntervalSince1970])
            refreshed+=1
        }
        return refreshed
    }
}

struct CreditStrip: View {
    @ObservedObject var brain: BrainModel
    var side = false
    var body: some View {
        let layout = side ? AnyLayout(VStackLayout(alignment:.leading,spacing:1)) : AnyLayout(HStackLayout(spacing:8))
        layout {
            Text("Est.").foregroundStyle(.secondary)
            ForEach(brain.credits.prefix(5)) { row in
                HStack(spacing: 3) {
                    Text(row.id.capitalized)
                    if let remaining = row.remaining {
                        ProgressView(value: remaining).tint(.green).frame(width: 20)
                        Text(remaining.formatted(.percent.precision(.fractionLength(0))))
                    } else { Text(row.tokens.formatted()) }
                }
                .help(row.label + (row.hours.map { " · \($0.formatted(.number.precision(.fractionLength(1)))) h remaining" } ?? ""))
            }
        }
        .lineLimit(1)
    }
}
