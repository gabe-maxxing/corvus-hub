import Foundation
import Darwin

final class AgentControl: @unchecked Sendable {
    private let lock=NSLock()
    private var process: Process?
    private var group: pid_t?
    private var cancelled=false
    private var suspended=false

    var stopped:Bool { lock.withLock { cancelled } }
    var paused:Bool { lock.withLock { suspended } }
    var canSignal:Bool { lock.withLock { process?.isRunning == true && !cancelled } }

    func attach(_ child:Process,group:pid_t?) {
        lock.withLock {
            process=child
            self.group=group
            if cancelled { Commands.signal(SIGKILL,process:child,group:group) }
        }
    }

    func detach() { lock.withLock { process=nil; group=nil; suspended=false } }

    func togglePause() {
        lock.withLock {
            guard let process, process.isRunning, !cancelled else { return }
            suspended.toggle()
            Commands.signal(suspended ? SIGSTOP : SIGCONT,process:process,group:group)
        }
    }

    func interrupt() {
        lock.withLock {
            cancelled=true
            if let process,process.isRunning { Commands.signal(SIGKILL,process:process,group:group) }
        }
    }
}

final class CommandRegistry: @unchecked Sendable {
    private let lock=NSLock()
    private var jobs:[UUID:AgentControl]=[:]
    private var closing=false

    func add(_ id:UUID,_ control:AgentControl) -> Bool {
        lock.withLock {
            guard !closing else { return false }
            jobs[id]=control
            return true
        }
    }

    func remove(_ id:UUID) { lock.withLock { _=jobs.removeValue(forKey:id) } }

    func stop() {
        let running=lock.withLock {
            closing=true
            return Array(jobs.values)
        }
        running.forEach { $0.interrupt() }
    }
}

struct AgentSeat: Identifiable {
    let id: String
    let agent: String
    let task: String
    let step: String?
    let progress: Double?
    let eta: String?
    let etaSeconds: Double?
    let started: Date?
    let last: Date
    let bus: String?
    let tokensPerMinute: Double?
    let cost: Double?
    let credit: String?
    let node: String?
    let t3Thread: String?

    @MainActor static func read(brain: BrainModel, reports: [Report]) -> [Self] {
        let local = (try? brain.store?.query("""
            SELECT n.*,e.ctrl AS latest_ctrl,e.body AS latest_body,e.created_at AS latest_at,
                   remote.id AS t3_id,remote.status AS t3_status
            FROM nodes n LEFT JOIN envelopes e ON e.sequence=(
              SELECT sequence FROM envelopes x WHERE x.parent_id=n.id OR x.parent_id IN (
                SELECT req.id FROM envelopes req WHERE req.parent_id=n.id AND req.ctrl='REQ'
              ) ORDER BY sequence DESC LIMIT 1
            )
            LEFT JOIN edges remote_link ON remote_link.source=n.id AND remote_link.kind='parent_of'
                 AND remote_link.target LIKE 't3:%'
            LEFT JOIN nodes remote ON remote.id=remote_link.target
            WHERE n.type='chat' AND n.status='running' AND n.id NOT LIKE 't3:%'
            ORDER BY n.created_at DESC LIMIT 100
            """)) ?? []
        let freshness=Date().addingTimeInterval(-86_400)
        let active=reports.filter { $0.task?.isEmpty == false && ($0.progress ?? 0)<100 && $0.updated>freshness }
        var seats:[Self]=[]
        for row in local {
            guard let id=row["id"],let agent=row["agent"] else { continue }
            let report=active.first { $0.id==agent }
            let envelope=row["latest_body"].flatMap { try? JSONDecoder().decode(Envelope.self,from:Data($0.utf8)) }
            let started=Double(row["created_at"] ?? "").map(Date.init(timeIntervalSince1970:))
            let last=Double(row["latest_at"] ?? "").map(Date.init(timeIntervalSince1970:)) ?? started ?? .distantPast
            seats.append(Self(id:id,agent:agent,task:row["raw_text"] ?? "",step:row["t3_status"] ?? report?.step ?? row["latest_ctrl"],
                              progress:report?.progress,eta:report?.eta,etaSeconds:report?.etaSeconds,
                              started:started,last:last,bus:envelope.map { $0.ctrl+" · "+String($0.payload.prefix(180)) },
                              tokensPerMinute:report?.tokensPerMinute,cost:report?.cost ?? Double(row["cost"] ?? ""),
                              credit:credit(agent,report,brain.credits),node:row["t3_id"] ?? id,t3Thread:row["t3_id"]))
        }
        let represented=Set(seats.map(\.agent))
        for report in active where !represented.contains(report.id) {
            let recent=(try? brain.store?.query("SELECT id,ctrl,body,created_at FROM envelopes WHERE sender=? OR recipient=? ORDER BY sequence DESC LIMIT 1",[report.id,report.id]))?.first
            let env=recent?["body"].flatMap { try? JSONDecoder().decode(Envelope.self,from:Data($0.utf8)) }
            let time=recent?["created_at"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
            seats.append(Self(id:"report:"+report.id,agent:report.agent,task:report.task ?? "",step:report.step,
                              progress:report.progress,eta:report.eta,etaSeconds:report.etaSeconds,started:report.startedAt.map(Date.init(timeIntervalSince1970:)),
                              last:time ?? report.updated,bus:env.map { $0.ctrl+" · "+String($0.payload.prefix(180)) },
                              tokensPerMinute:report.tokensPerMinute,cost:report.cost,credit:credit(report.id,report,brain.credits),
                              node:recent?["id"].map { "bus:"+$0 },t3Thread:nil))
        }
        return seats.sorted {
            let a = $0.etaSeconds ?? parseETA($0.eta) ?? .infinity
            let b = $1.etaSeconds ?? parseETA($1.eta) ?? .infinity
            return a == b ? $0.id < $1.id : a < b
        }
    }

    private static func parseETA(_ value:String?) -> Double? {
        guard let value,let match=value.range(of:#"[0-9]+(?:\.[0-9]+)?\s*(?:h|min|s)\b"#,options:[.regularExpression,.caseInsensitive]) else { return nil }
        let part=value[match].lowercased()
        guard let number=Double(part.prefix { $0.isNumber || $0=="." }) else { return nil }
        return number*(part.hasSuffix("h") ? 3600 : part.hasSuffix("min") ? 60 : 1)
    }

    private static func credit(_ agent:String,_ report:Report?,_ credits:[CreditRow]) -> String? {
        if let amount=report?.creditsLeft { return amount.formatted() }
        return credits.first { $0.id==agent.lowercased() }?.remaining.map { $0.formatted(.percent.precision(.fractionLength(0)))+" est." }
    }
}
