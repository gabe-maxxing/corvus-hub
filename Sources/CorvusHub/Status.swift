import Foundation
import Network
import Darwin

struct Report: Decodable, Identifiable {
    let agent: String
    let task: String?
    let progress: Double?
    let eta: String?
    let creditsLeft: Double?
    var updated = Date()
    var id: String { agent.lowercased() }

    enum CodingKeys: String, CodingKey {
        case agent, task, progress, eta
        case creditsLeft = "credits_left"
    }

    static func parse(_ data: Data) throws -> Self {
        let report = try JSONDecoder().decode(Self.self, from: data)
        let trimmed = report.agent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == report.agent, trimmed.count <= 64,
              (report.task?.count ?? 0) <= 512, (report.eta?.count ?? 0) <= 128,
              report.progress.map({ (0...100).contains($0) }) ?? true,
              report.creditsLeft.map({ $0.isFinite && $0 >= 0 }) ?? true else {
            throw HubError("Invalid status report fields.")
        }
        return report
    }
}

final class StatusServer {
    static let maxBody = 16_384
    private let queue = DispatchQueue(label: "gent.corvus.hub.status")
    private let onReport: (Report) -> Void
    private let onState: (String) -> Void
    private var listener: NWListener?
    private var enabled = false
    private var clients: [ObjectIdentifier: NWConnection] = [:]

    init(onReport: @escaping (Report) -> Void, onState: @escaping (String) -> Void) {
        self.onReport = onReport
        self.onState = onState
    }

    func start() {
        queue.async { [self] in
            enabled = true
            openListener()
        }
    }

    private func retry() {
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.openListener() }
    }

    private func openListener() {
        guard enabled, listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: 7777)
        do {
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready: self.onState("127.0.0.1:7777")
                case .failed(let error):
                    self.onState("Retrying — \(error.localizedDescription)")
                    self.listener = nil
                    listener.cancel()
                    self.retry()
                case .waiting(let error):
                    self.onState("Waiting — \(error.localizedDescription)")
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) ?? connection.cancel() }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            onState("Retrying — \(error.localizedDescription)")
            retry()
        }
    }

    func stop() {
        queue.async { [self] in
            enabled = false
            listener?.cancel()
            listener = nil
            for connection in clients.values { connection.cancel() }
            clients.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard clients.count < 32 else { connection.cancel(); return }
        let id = ObjectIdentifier(connection)
        clients[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.clients.removeValue(forKey: id)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [weak connection] in connection?.cancel() }
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            guard let self, error == nil else { connection.cancel(); return }
            var input = buffer
            if let data { input.append(data) }
            if input.count > Self.maxBody + 4096 { self.respond(connection, "413 Payload Too Large"); return }
            if self.handle(connection, input: input) { return }
            if done { self.respond(connection, "400 Bad Request"); return }
            self.read(connection, buffer: input)
        }
    }

    private func handle(_ connection: NWConnection, input: Data) -> Bool {
        guard let divider = input.range(of: Data("\r\n\r\n".utf8)) else {
            if input.count > 4096 { respond(connection, "431 Request Header Fields Too Large"); return true }
            return false
        }
        guard divider.lowerBound <= 4096,
              let header = String(data: input[..<divider.lowerBound], encoding: .utf8) else {
            respond(connection, "400 Bad Request"); return true
        }
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        guard request.count == 3, ["HTTP/1.0", "HTTP/1.1"].contains(request[2]) else {
            respond(connection, "400 Bad Request"); return true
        }
        guard request[1] == "/status" else { respond(connection, "404 Not Found"); return true }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, fields[pair[0].lowercased()] == nil else {
                respond(connection, "400 Bad Request"); return true
            }
            fields[pair[0].lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
        }
        if let host = fields["host"], !["127.0.0.1:7777", "127.0.0.1", "localhost:7777", "localhost"].contains(host.lowercased()) {
            respond(connection, "403 Forbidden"); return true
        }
        guard fields["origin"] == nil else { respond(connection, "403 Forbidden"); return true }
        if request[0] == "GET" { respond(connection, "200 OK", body: #"{"ready":true}"#); return true }
        guard request[0] == "POST" else { respond(connection, "405 Method Not Allowed"); return true }
        guard fields["content-type"]?.split(separator: ";").first?.lowercased() == "application/json" else {
            respond(connection, "415 Unsupported Media Type"); return true
        }
        guard fields["transfer-encoding"] == nil, let length = fields["content-length"].flatMap(Int.init), length > 0 else {
            respond(connection, "400 Bad Request"); return true
        }
        guard length <= Self.maxBody else { respond(connection, "413 Payload Too Large"); return true }
        guard input.count - divider.upperBound >= length else { return false }
        do {
            let body = input[divider.upperBound..<(divider.upperBound + length)]
            onReport(try Report.parse(Data(body)))
            respond(connection, "204 No Content")
        } catch { respond(connection, "400 Bad Request") }
        return true
    }

    private func respond(_ connection: NWConnection, _ code: String, body: String = "") {
        let raw = "HTTP/1.1 \(code)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(raw.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}

final class NetworkMonitor {
    private let monitor = NWPathMonitor()
    init(onChange: @escaping (String) -> Void) {
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { onChange("Offline"); return }
            let interface = path.usesInterfaceType(.wifi) ? "Wi-Fi"
                : path.usesInterfaceType(.wiredEthernet) ? "Ethernet" : "Online"
            onChange(interface + (path.isExpensive ? " · Metered" : ""))
        }
        monitor.start(queue: DispatchQueue(label: "gent.corvus.hub.network"))
    }

    deinit { monitor.cancel() }
}

struct CPUCounters {
    var busy: UInt64 = 0
    var idle: UInt64 = 0

    static func read() -> Self {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return Self() }
        let (user, system, idle, nice) = info.cpu_ticks
        return Self(busy: UInt64(user) + UInt64(system) + UInt64(nice), idle: UInt64(idle))
    }

    func usage(since old: Self) -> Double {
        guard busy >= old.busy, idle >= old.idle, busy + idle > old.busy + old.idle else { return 0 }
        return Double(busy - old.busy) / Double(busy + idle - old.busy - old.idle)
    }
}

struct Metric: Identifiable {
    var id = Date()
    let cpu: Double
    let ram: Double
    let disk: Double
    let free: Int64

    static func read(cpu: Double) -> Self {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        mach_port_deallocate(mach_task_self_, host)
        let active = UInt64(info.active_count) + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        let ram = result == KERN_SUCCESS ? Double(active * UInt64(getpagesize())) / Double(ProcessInfo.processInfo.physicalMemory) : 0
        let fs = try? FileManager.default.attributesOfFileSystem(forPath: HubPaths.home.path)
        let free = (fs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        let total = (fs?[.systemSize] as? NSNumber)?.doubleValue ?? 0
        return Self(cpu: cpu, ram: min(ram, 1), disk: total > 0 ? 1 - Double(free) / total : 0, free: free)
    }
}
