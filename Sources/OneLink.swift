import CryptoKit
import Foundation

// MARK: - The link between a window and its owner One ("Connect to my One", Omar, Dec 9 2026)

/// One lives on one Mac (the owner, e.g. the Mac mini at home); a laptop's One is a window onto it (OneRole.swift).
/// They talk over one line-JSON stream:
///
///   window's One ──ssh (Tailscale)──▶ `One --link` on the owner ──Unix socket──▶ the owner's running One
///
/// - The owner listens on `<support>/link.sock`, readable by its own user only (0600). Nothing listens on the
///   network: SSH (the owner Mac's own login, with the window's key) is the only way in, so there's no port to open
///   at home and no token to leak.
/// - `One --link` is what SSH runs on the owner. It only pipes its stdin/stdout to that socket.
/// - The window starts `ssh -T owner "One --link"`, says hello with its version, and keeps the stream up: when
///   the laptop sleeps, wakes or changes networks it reconnects by itself, waiting 1 s, 2 s, 4 s… up to 30 s.
/// - Proving it on one Mac: owner `local:<support folder>` runs `One --link` here with that folder, no SSH.
///
/// Every message is one JSON object per line with a type `t`. A message with an `id` gets exactly one reply with the
/// same `id`; one without (`note`s from the owner) is pushed to `onMessage`.
enum LinkWire {
    static func encode(_ j: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(j), var d = try? JSONSerialization.data(withJSONObject: j) else { return nil }
        d.append(0x0A)
        return d
    }

    /// Takes every whole line out of `buf`; a line that isn't a JSON object is dropped.
    static func take(_ buf: inout Data) -> [[String: Any]] {
        var out: [[String: Any]] = []
        while let nl = buf.firstIndex(of: 0x0A) {
            let line = buf[buf.startIndex..<nl]
            buf.removeSubrange(buf.startIndex...nl)
            if let j = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] { out.append(j) }
        }
        return out
    }

    static func writeAll(_ fd: Int32, _ d: Data) -> Bool {
        d.withUnsafeBytes { raw -> Bool in
            guard var p = raw.baseAddress else { return true }
            var left = raw.count
            while left > 0 {
                let n = write(fd, p, left)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                left -= n
                p = p.advanced(by: n)
            }
            return true
        }
    }

    /// The Unix socket's path. Unix sockets take at most 103 bytes; a longer support folder (a test's scratch folder)
    /// gets a short stand-in in /tmp named from the folder, so the relay finds the same one.
    static func socketPath(_ support: URL = Env.support) -> String {
        let p = support.appendingPathComponent("link.sock").path
        if p.utf8.count < 100 { return p }
        let h = SHA256.hash(data: Data(support.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "/tmp/one-link-\(getuid())-\(h).sock"
    }

    static func address(_ path: String) -> sockaddr_un? {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        return a
    }

    static func connect(_ path: String) -> Int32? {
        guard var a = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let r = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if r != 0 {
            close(fd)
            return nil
        }
        return fd
    }

    /// This One's version: both ends must run the same One, or the window says so.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }
}

// MARK: - The owner's side: one socket, any number of windows

final class LinkServer: @unchecked Sendable {
    static let shared = LinkServer()
    typealias Handler = ([String: Any]) -> [String: Any]
    private let lock = NSLock()
    private var handlers: [String: Handler] = [:]
    private var listenFD: Int32 = -1
    private var clients: [Int32] = []
    private(set) var path = ""
    /// The version this owner says it runs (a test plays an older owner).
    var versionOverride: String?

    init() {
        on("ping") { _ in ["t": "pong"] }
    }

    /// What the owner does for a message of type `t`; the reply gets the asker's `id` back.
    func on(_ t: String, _ h: @escaping Handler) {
        lock.lock()
        handlers[t] = h
        lock.unlock()
    }

    var listening: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listenFD >= 0
    }

    var windows: Int {
        lock.lock()
        defer { lock.unlock() }
        return clients.count
    }

    /// The owner's One at launch. A window never listens: it has nothing of its own to show.
    @discardableResult
    func startIfOwner() -> Bool {
        guard OneRole.mayRun("link server") else { return false }
        return start()
    }

    /// Listens on the socket (a stale one from a crash is replaced). Returns false if it couldn't.
    @discardableResult
    func start(path p: String = LinkWire.socketPath()) -> Bool {
        if listening { return true }
        guard var a = LinkWire.address(p) else { return false }
        unlink(p)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        let old = umask(0o177)  // born 0600: no moment where another user could connect
        let r = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard r == 0, chmod(p, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd)
            return false
        }
        lock.lock()
        listenFD = fd
        path = p
        lock.unlock()
        let t = Thread { [weak self] in self?.acceptLoop(fd) }
        t.name = "one.link-server"
        t.start()
        return true
    }

    /// Stops listening and drops every window (they reconnect when it's back).
    func stop() {
        lock.lock()
        let fd = listenFD
        let cs = clients
        listenFD = -1
        clients = []
        let p = path
        lock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
            unlink(p)
        }
        for c in cs { shutdown(c, SHUT_RDWR) }
    }

    /// Sends a `note` to every window (the screen's changes, from part 3 on).
    func broadcast(_ j: [String: Any]) {
        guard let d = LinkWire.encode(j) else { return }
        lock.lock()
        let cs = clients
        lock.unlock()
        for c in cs { _ = LinkWire.writeAll(c, d) }
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 {
                if errno == EINTR { continue }
                return  // stopped
            }
            var on: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            lock.lock()
            clients.append(c)
            lock.unlock()
            let t = Thread { [weak self] in self?.serve(c) }
            t.name = "one.link-window"
            t.start()
        }
    }

    private func serve(_ c: Int32) {
        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        reading: while true {
            let n = read(c, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            buf.append(contentsOf: chunk[0..<n])
            for m in LinkWire.take(&buf) {
                guard let reply = answer(m), let d = LinkWire.encode(reply) else { continue }
                if !LinkWire.writeAll(c, d) { break reading }
            }
        }
        lock.lock()
        clients.removeAll { $0 == c }
        lock.unlock()
        close(c)
    }

    /// The reply to one message, or nil for one that wants none.
    func answer(_ m: [String: Any]) -> [String: Any]? {
        let t = m["t"] as? String ?? ""
        var r: [String: Any]
        if t == "hello" {
            let theirs = m["v"] as? String ?? ""
            let mine = versionOverride ?? LinkWire.version
            r = ["t": "hello", "v": mine, "ok": theirs == mine]
        } else {
            lock.lock()
            let h = handlers[t]
            lock.unlock()
            r = h?(m) ?? ["t": "error", "why": "unknown", "of": t]
        }
        guard let id = m["id"] else { return t == "hello" ? r : nil }
        r["id"] = id
        return r
    }
}

// MARK: - `One --link`: what SSH runs on the owner Mac

enum LinkRelay {
    /// Pipes stdin and stdout to the owner's socket until either side ends. No owner running there: one line saying
    /// so (the window shows it in plain words), exit 3.
    static func cli(_ args: [String]) -> Int32? {
        guard args.contains("--link") else { return nil }
        signal(SIGPIPE, SIG_IGN)
        guard let fd = Optional<Int32>.none else {  // RED: the relay doesn't reach the owner yet
            if let d = LinkWire.encode(["t": "error", "why": "no-owner"]) { _ = LinkWire.writeAll(STDOUT_FILENO, d) }
            return 3
        }
        let up = Thread {
            pump(STDIN_FILENO, fd)
            shutdown(fd, SHUT_WR)  // the window left: let the owner see it, then the socket ends
        }
        up.start()
        pump(fd, STDOUT_FILENO)
        return 0
    }

    private static func pump(_ from: Int32, _ to: Int32) {
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(from, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return }
            if !LinkWire.writeAll(to, Data(chunk[0..<n])) { return }
        }
    }
}

// MARK: - The window's side

final class OneLink: @unchecked Sendable {
    static let shared = OneLink()

    enum State: Equatable {
        case off
        case connecting
        case connected(owner: String)
        /// Both ends must run the same One: the window says which, and waits for the update.
        case mismatch(owner: String, mine: String)
        case unreachable(String)
    }

    private let lock = NSLock()
    private var _state: State = .off
    private var proc: Process?
    private var input: FileHandle?
    private var waiting: [String: (([String: Any]) -> Void)] = [:]
    private var running = false
    private var nextID = 0
    var onState: ((State) -> Void)?
    var onMessage: (([String: Any]) -> Void)?
    /// The waits between tries (tests shorten them).
    var backoff: [Double] = [1, 2, 4, 8, 15, 30]

    var state: State {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    private func set(_ s: State) {
        lock.lock()
        let changed = _state != s
        _state = s
        lock.unlock()
        if changed { onState?(s) }
    }

    /// The program that reaches the owner. `local:<folder>` is a One on this Mac with that support folder.
    static func command(owner: String, app: String = Bundle.main.executablePath ?? "/Applications/One.app/Contents/MacOS/One")
        -> (exe: String, args: [String], env: [String: String]?)
    {
        if owner.hasPrefix("local:") {
            var env = ProcessInfo.processInfo.environment
            env["ONE_SUPPORT_DIR"] = String(owner.dropFirst(6))
            return (app, ["--link"], env)
        }
        // No password ever: the window's own key (the Move button puts it on the owner), or the person's ssh setup.
        var a = [
            "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o",
            "ServerAliveCountMax=2",
        ]
        let key = Env.support.appendingPathComponent("keys/owner").path
        if FileManager.default.fileExists(atPath: key) { a += ["-i", key, "-o", "IdentitiesOnly=yes"] }
        a += [owner, "'/Applications/One.app/Contents/MacOS/One' --link"]
        return ("/usr/bin/ssh", a, nil)
    }

    /// Keeps the stream to `owner` up until `stop()`.
    func start(owner: String) {
        signal(SIGPIPE, SIG_IGN)  // a write to a dropped link fails quietly; by default it would end One (exit 141)
        lock.lock()
        if running {
            lock.unlock()
            return
        }
        running = true
        lock.unlock()
        let t = Thread { [weak self] in self?.keepUp(owner) }
        t.name = "one.link"
        t.start()
    }

    func stop() {
        lock.lock()
        running = false
        let p = proc
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
        set(.off)
    }

    /// Sends one message with no reply wanted.
    @discardableResult
    func send(_ j: [String: Any]) -> Bool {
        lock.lock()
        let h = input
        lock.unlock()
        guard let h, let d = LinkWire.encode(j) else { return false }
        return (try? h.write(contentsOf: d)) != nil
    }

    /// Sends one message and waits for its reply (nil: no link, or no reply in time).
    func ask(_ j: [String: Any], timeout: Double = 10) -> [String: Any]? {
        lock.lock()
        nextID += 1
        let id = "w\(nextID)"
        lock.unlock()
        let sem = DispatchSemaphore(value: 0)
        var reply: [String: Any]?
        lock.lock()
        waiting[id] = { r in
            reply = r
            sem.signal()
        }
        lock.unlock()
        var m = j
        m["id"] = id
        guard send(m), sem.wait(timeout: .now() + timeout) == .success else {
            lock.lock()
            waiting[id] = nil
            lock.unlock()
            return nil
        }
        return reply
    }

    private var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    private func keepUp(_ owner: String) {
        var tries = 0
        while isRunning {
            set(.connecting)
            let r = once(owner)
            guard isRunning else { break }
            if case .mismatch = state {
                Thread.sleep(forTimeInterval: 60)  // an update is on its way to one side; no point trying fast
                continue
            }
            if r { tries = 0 }
            let wait = backoff[min(tries, backoff.count - 1)]
            tries += 1
            Thread.sleep(forTimeInterval: wait)
        }
    }

    /// One connection, from start to drop. True if it got as far as a hello.
    private func once(_ owner: String) -> Bool {
        let c = OneLink.command(owner: owner)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: c.exe)
        p.arguments = c.args
        if let e = c.env { p.environment = e }
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe
        do { try p.run() } catch {
            set(.unreachable("couldn't start the connection: \(error.localizedDescription)"))
            return false
        }
        lock.lock()
        proc = p
        input = inPipe.fileHandleForWriting
        lock.unlock()
        var helloed = false
        _ = send(["t": "hello", "v": LinkWire.version])
        var buf = Data()
        let out = outPipe.fileHandleForReading
        while true {
            let d = out.availableData
            if d.isEmpty { break }
            buf.append(d)
            for m in LinkWire.take(&buf) {
                let t = m["t"] as? String ?? ""
                if t == "hello" {
                    let theirs = m["v"] as? String ?? "?"
                    helloed = true
                    set((m["ok"] as? Bool ?? false) ? .connected(owner: theirs) : .mismatch(owner: theirs, mine: LinkWire.version))
                } else if t == "error", m["why"] as? String == "no-owner" {
                    set(.unreachable("One isn't running on that Mac"))
                } else if let id = m["id"] as? String {
                    lock.lock()
                    let w = waiting.removeValue(forKey: id)
                    lock.unlock()
                    w?(m)
                } else {
                    onMessage?(m)
                }
            }
        }
        p.waitForExit()
        lock.lock()
        proc = nil
        input = nil
        let lost = waiting
        waiting = [:]
        lock.unlock()
        for (_, w) in lost { w(["t": "error", "why": "lost"]) }
        if case .connected = state {
            set(.unreachable("lost the connection"))
        } else if case .connecting = state {
            let e = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            set(.unreachable(OneLink.plain(e)))
        }
        return helloed
    }

    /// SSH's own words, in plain ones.
    static func plain(_ ssh: String) -> String {
        let s = ssh.lowercased()
        if s.contains("could not resolve") || s.contains("no route") || s.contains("timed out") {
            return "can't reach that Mac (is it on, and is Tailscale on here?)"
        }
        if s.contains("permission denied") { return "that Mac didn't let this one in yet" }
        if s.contains("connection refused") { return "that Mac doesn't allow remote login" }
        return "can't reach your One"
    }
}
