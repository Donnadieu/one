import CryptoKit
import Darwin
import Foundation

// The gateway's admitted owner message reaches One over a local socket. The payload
// is not trusted until the kernel says it came from the exact gateway One started.
final class OwnerRoomCapServer: @unchecked Sendable {
    static let shared = OwnerRoomCapServer()
    private let lock = NSLock()
    private var listener: Int32 = -1

    static func path(_ support: URL = Env.support) -> String {
        let long = support.appendingPathComponent("owner-cap.sock").path
        if long.utf8.count < 100 { return long }
        let digest = SHA256.hash(data: Data(support.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "/tmp/one-owner-cap-\(getuid())-\(digest).sock"
    }

    func start() {
        guard !Env.selfTest, !Env.commandLine, OneRole.mayRun("owner cap server") else { return }
        lock.lock()
        defer { lock.unlock() }
        guard listener < 0, let address = LinkWire.address(Self.path()) else { return }
        let path = Self.path()
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        unlink(path)
        var a = address
        let old = umask(0o177)
        let bound = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 4) == 0 else {
            close(fd)
            return
        }
        listener = fd
        let thread = Thread { [weak self] in self?.serve(fd) }
        thread.name = "one.owner-room-control"
        thread.start()
    }

    private func serve(_ fd: Int32) {
        while true {
            let peer = accept(fd, nil, nil)
            if peer < 0 { continue }
            handle(peer)
        }
    }

    private func handle(_ fd: Int32) {
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0,
            size == MemoryLayout<pid_t>.size, Self.trusted(pid)
        else {
            reply("I can't verify One's phone connection. No room rule changed.", fd)
            return
        }
        var body = Data()
        var bytes = [UInt8](repeating: 0, count: 1024)
        while body.count < 8192 {
            let n = read(fd, &bytes, min(bytes.count, 8192 - body.count))
            if n <= 0 { break }
            body.append(contentsOf: bytes.prefix(n))
            if body.contains(0x0A) { break }
        }
        guard let line = body.firstIndex(of: 0x0A),
            let payload = (try? JSONSerialization.jsonObject(with: Data(body[..<line]))) as? [String: String],
            payload["channel"] == Messenger.botChat,
            let owner = Messenger.envValue("TELEGRAM_HOME_CHANNEL"), !owner.isEmpty,
            payload["principal"] == owner, payload["chat"] == owner,
            let message = payload["message_id"], message.isEmpty || Int(message) != nil,
            let text = payload["text"], OwnerRoomControls.handles(text)
        else {
            reply("I can't verify that owner request. No room rule changed.", fd)
            return
        }
        Task { @MainActor in
            let who = OwnerRoomControls.Principal(channel: Messenger.botChat, owner: owner, chat: owner, messageID: message)
            self.reply(OwnerRoomControls.take(text, from: who), fd)
        }
    }

    /// The peer is the engine's own phone gateway for One's home: the one One started, or the gateway the engine
    /// recorded for this same home (One often finds one already running after its own restart). Anything else, an
    /// agent's script included, is refused. Even a forged peer can't approve: the code only goes to the owner's chat.
    static func trusted(_ pid: pid_t) -> Bool {
        guard pid > 1, GatewayGuard.isGateway(GatewayGuard.arguments(of: pid)) else { return false }
        if let launched = Messenger.proc, launched.isRunning, launched.processIdentifier == pid { return true }
        guard GatewayGuard.recordedPID() == pid, let d = try? Data(contentsOf: GatewayGuard.pidFile),
            let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let home = j["hermes_home"] as? String
        else { return false }
        return URL(fileURLWithPath: home).resolvingSymlinksInPath().pathComponents
            == Env.hermesHome.resolvingSymlinksInPath().pathComponents
    }

    private func reply(_ text: String, _ fd: Int32) {
        defer { close(fd) }
        guard let data = LinkWire.encode(["reply": text]) else { return }
        _ = LinkWire.writeAll(fd, data)
    }
}
