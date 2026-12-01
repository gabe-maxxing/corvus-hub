import SwiftUI

struct GitHubThread: Decodable, Identifiable {
    struct Subject: Decodable {
        let title: String
        let type: String
        let url: URL?
    }

    struct Repository: Decodable {
        let full_name: String
    }

    let id: String
    let reason: String
    let unread: Bool
    let subject: Subject
    let repository: Repository

    var destination: URL {
        let fallback = URL(string: "https://github.com/notifications")!
        guard let repo = GitHubInbox.repositoryURL(repository.full_name) else { return fallback }
        guard let api = subject.url, api.scheme == "https", api.host == "api.github.com",
              api.user == nil, api.password == nil, api.port == nil else { return fallback }
        let components = api.pathComponents
        let ownerAndRepo = repository.full_name.split(separator: "/").map(String.init)
        guard components.count == 6, components[1] == "repos",
              Array(components[2...3]).map({ $0.lowercased() }) == ownerAndRepo.map({ $0.lowercased() }),
              GitHubInbox.validNumber(components[5]) else { return fallback }
        switch components[4] {
        case "pulls": return repo.appendingPathComponent("pull").appendingPathComponent(components[5])
        case "issues", "discussions": return repo.appendingPathComponent(components[4]).appendingPathComponent(components[5])
        case "releases": return repo.appendingPathComponent("releases")
        default: return fallback
        }
    }
}

enum GitHubInbox {
    static let hubRepository = URL(string: "https://github.com/gabe-maxxing/corvus-hub")!

    static func repositoryName(_ input: String) -> String? {
        var name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URLComponents(string: name), url.scheme != nil {
            guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com",
                  url.port == nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
            name = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if name.hasSuffix(".git") { name.removeLast(4) }
        return repositoryURL(name) == nil ? nil : name
    }

    static func repositoryURL(_ name: String) -> URL? {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts.allSatisfy({ part in
                  part != "." && part != ".." && part.range(of: #"^[a-zA-Z0-9._-]{1,100}$"#, options: .regularExpression) != nil
              }) else { return nil }
        return URL(string: "https://github.com")!.appendingPathComponent(String(parts[0])).appendingPathComponent(String(parts[1]))
    }

    static func validNumber(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 30 && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func read() async throws -> [GitHubThread] {
        let output = try await Commands.run(["gh", "api", "--hostname", "github.com", "notifications?all=false&per_page=50"],
                                            timeout: 15, byteLimit: 700_000)
        return try JSONDecoder().decode([GitHubThread].self, from: Data(output.utf8)).filter(\.unread)
    }

    static func markRead(_ id: String) async throws {
        guard validNumber(id) else { throw HubError("Invalid GitHub notification ID.") }
        _ = try await Commands.run(["gh", "api", "--hostname", "github.com", "--method", "PATCH", "notifications/threads/" + id],
                                   timeout: 15)
    }
}

struct GitHubNotifications: View {
    @State private var threads: [GitHubThread] = []
    @State private var loading = false
    @State private var reading: String?
    @State private var failure = ""
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("GitHub unread").font(.headline)
                Spacer()
                Button("Refresh") { Task { await refresh() } }.disabled(loading || reading != nil)
                Link("Open GitHub inbox", destination: URL(string: "https://github.com/notifications")!)
            }
            if loading && threads.isEmpty { ProgressView().controlSize(.small) }
            if !loading && threads.isEmpty && failure.isEmpty { Text("No unread notifications.").foregroundStyle(.secondary) }
            if !failure.isEmpty { Text(failure).foregroundStyle(.secondary) }
            ForEach(threads.prefix(compact ? 5 : 50)) { thread in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Link(thread.subject.title, destination: thread.destination)
                        Text(thread.repository.full_name + " · " + thread.reason.replacingOccurrences(of: "_", with: " "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Mark read") { Task { await markRead(thread) } }.disabled(loading || reading != nil)
                }
                Divider()
            }
            if compact && threads.count > 5 {
                Text("\(threads.count) unread in this batch").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task {
            await refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(90)) } catch { break }
                await refresh()
            }
        }
    }

    private func refresh() async {
        guard !loading, reading == nil else { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await GitHubInbox.read()
            guard !Task.isCancelled else { return }
            threads = result
            failure = ""
        } catch {
            if !Task.isCancelled {
                failure = "Couldn’t load the inbox. Check GitHub CLI sign-in and notification access."
            }
        }
    }

    private func markRead(_ thread: GitHubThread) async {
        guard reading == nil, !loading else { return }
        reading = thread.id
        defer { reading = nil }
        do {
            try await GitHubInbox.markRead(thread.id)
            threads.removeAll { $0.id == thread.id }
            failure = ""
        } catch { failure = "GitHub couldn’t mark this notification as read." }
    }
}

struct GitHubWorkspace: View {
    @ObservedObject var hub: Hub
    @State private var repository = ""
    @State private var message = ""
    private let defaults = ["gabe-maxxing/corvus-hub", "gabe-maxxing/corvus-agents", "gabe-maxxing/corvus-noctis",
                            "Corvus-gent/loading-website"]

    private var repositories: [String] {
        let config = try? Manifest(hub.themeText)
        return config?.read([String].self, "github_repos", section: "studio") ?? defaults.filter { GitHubInbox.repositoryURL($0) != nil }
    }

    var body: some View {
        Page("GitHub") {
            HStack {
                Link("Corvus Hub on GitHub", destination: GitHubInbox.hubRepository)
                Link("My pull requests", destination: URL(string: "https://github.com/pulls")!)
                Link("My issues", destination: URL(string: "https://github.com/issues")!)
                Link("Review requests", destination: URL(string: "https://github.com/pulls/review-requested")!)
            }
            GroupBox("Pinned repositories") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(repositories, id: \.self) { name in
                        if let url = GitHubInbox.repositoryURL(name) {
                            HStack {
                                Link(name, destination: url)
                                Spacer()
                                Link("Issues", destination: url.appendingPathComponent("issues"))
                                Link("PRs", destination: url.appendingPathComponent("pulls"))
                                Link("Actions", destination: url.appendingPathComponent("actions"))
                                Link("Releases", destination: url.appendingPathComponent("releases"))
                                Button("Unpin") { save(repositories.filter { $0 != name }) }
                            }
                        }
                    }
                    HStack {
                        TextField("GitHub URL or owner/repository", text: $repository).textFieldStyle(.roundedBorder)
                        Button("Pin repository") {
                            if let name = GitHubInbox.repositoryName(repository), save(repositories + [name]) { repository = "" }
                        }.disabled(GitHubInbox.repositoryName(repository) == nil)
                    }
                    if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GitHubNotifications()
        }
    }

    @discardableResult private func save(_ items: [String]) -> Bool {
        var seen = Set<String>()
        do {
            try hub.updateStudio(["github_repos": Manifest.literal(items.filter { seen.insert($0.lowercased()).inserted })])
            message = ""
            return true
        } catch { message = error.localizedDescription; return false }
    }
}
