import Darwin
import Foundation

final class BusAccess {
    private let descriptor: Int32
    let token: String

    init(folder: URL) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var info = stat()
        guard lstat(folder.path,&info)==0, info.st_uid==geteuid(), info.st_mode & S_IFMT == S_IFDIR,
              chmod(folder.path,0o700)==0 else { throw HubError("Bus directory must be owned by the current user.") }
        let lockFile=folder.appendingPathComponent("owner.lock")
        let fd=Darwin.open(lockFile.path,O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard fd>=0 else { throw HubError("Cannot open bus lock.") }
        guard flock(fd,LOCK_EX | LOCK_NB)==0 else { close(fd);throw HubError("Another Hub owns the bus directory.") }
        do {
            token=try Self.tokenFile(folder.appendingPathComponent("token"))
            descriptor=fd
        } catch { close(fd);throw error }
    }

    deinit { close(descriptor) }

    private static func tokenFile(_ path: URL) throws -> String {
        var info=stat()
        if lstat(path.path,&info) != 0,errno==ENOENT {
            try HubPaths.write(UUID().uuidString.lowercased()+UUID().uuidString.lowercased(),to:path)
        }
        guard lstat(path.path,&info)==0,info.st_uid==geteuid(),info.st_mode & S_IFMT==S_IFREG,
              info.st_size<=256,chmod(path.path,0o600)==0 else { throw HubError("Invalid bus token file.") }
        let value=try String(contentsOf:path,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.range(of:#"^[A-Za-z0-9._~-]{32,128}$"#,options:.regularExpression) != nil else { throw HubError("Invalid bus token.") }
        return value
    }

    func scopedTokens(_ agents: [String],in folder: URL) throws -> [String:String] {
        let agents=Set(agents)
        guard agents.count<=30,agents.allSatisfy({
            $0 != "hub" && $0.range(of:#"^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$"#,options:.regularExpression) != nil
        }) else { throw HubError("Invalid tailnet agent IDs.") }
        var values: [String:String]=[:]
        for agent in agents {
            let value=try Self.tokenFile(folder.appendingPathComponent("agent-"+agent+".token"))
            guard value != token,!values.values.contains(value) else { throw HubError("Duplicate bus credentials.") }
            values[agent]=value
        }
        return values
    }

    static func authorize(_ header: String?,token:String) -> Bool {
        guard let header,header.hasPrefix("Bearer ") else { return false }
        let supplied=Array(header.dropFirst(7).utf8)
        let expected=Array(token.utf8)
        guard supplied.count==expected.count else { return false }
        return zip(supplied,expected).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    func removeStaleSocket(_ url: URL) throws {
        var info=stat()
        guard lstat(url.path,&info)==0 else {
            if errno==ENOENT { return }
            throw HubError("Cannot inspect the bus socket.")
        }
        guard info.st_uid==geteuid(),info.st_mode & S_IFMT==S_IFSOCK else {
            throw HubError("The bus path is not a socket owned by the current user.")
        }
        var local=sockaddr_un()
        let bytes=Array(url.path.utf8CString)
        guard bytes.count<MemoryLayout.size(ofValue:local.sun_path) else { throw HubError("Bus socket path is too long.") }
        local.sun_family=sa_family_t(AF_UNIX)
        local.sun_len=UInt8(2+bytes.count)
        withUnsafeMutableBytes(of:&local.sun_path) { pointer in pointer.copyBytes(from:bytes.map { UInt8(bitPattern:$0) }) }
        let client=socket(AF_UNIX,SOCK_STREAM,0)
        guard client>=0 else { throw HubError("Cannot probe the bus socket.") }
        defer { close(client) }
        _=fcntl(client,F_SETFL,O_NONBLOCK)
        let addressLength=socklen_t(local.sun_len)
        let result=withUnsafePointer(to:&local) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) { connect(client,$0,addressLength) }
        }
        guard result != 0, errno==ECONNREFUSED else { throw HubError("A process already owns the bus socket.") }
        try FileManager.default.removeItem(at:url)
    }

    static func tailscaleAddress(_ value: String?) -> String? {
        guard let value else { return nil }
        let parts=value.split(separator:".",omittingEmptySubsequences:false)
        guard parts.count==4 else { return nil }
        let digits=parts.compactMap { UInt8($0) }
        guard digits.count==4,digits[0]==100,(64...127).contains(digits[1]),
              digits.map(String.init).joined(separator:".")==value else { return nil }
        return value
    }
}
