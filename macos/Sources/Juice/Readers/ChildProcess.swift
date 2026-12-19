import Foundation
import Darwin

/// A small posix_spawn wrapper: runs a child in its own session (so the whole group can be killed on timeout),
/// either with plain pipes or inside a pseudo-terminal. Every use has a timeout.
final class ChildProcess: @unchecked Sendable {
    enum Mode { case pipes, pty(rows: UInt16, cols: UInt16) }

    private let lock = NSLock()
    private var outBuf = Data()
    private var errBuf = Data()
    private var pid: pid_t = 0
    private var inFD: Int32 = -1          // we write here (stdin pipe, or the pty master)
    private var outFD: Int32 = -1         // we read here (stdout pipe, or the pty master)
    private var errFD: Int32 = -1
    private var exited = false
    private var exitStatus: Int32 = 0
    private var readersOpen = 0
    private var killed = false
    private(set) var launchError: String?

    var isPTY: Bool { if case .pty = mode { return true }; return false }
    private let mode: Mode

    init(path: String, args: [String], env: [String: String], cwd: String? = nil, mode: Mode = .pipes) {
        self.mode = mode
        do { try start(path: path, args: args, env: env, cwd: cwd) }
        catch { launchError = "\(error)" }
    }

    deinit {
        terminateNow()
        if !isPTY, inFD >= 0 { close(inFD) }
    }

    // MARK: start

    private struct SpawnError: Error, CustomStringConvertible {
        var description: String
    }

    private func start(path: String, args: [String], env: [String: String], cwd: String?) throws {
        var fa: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fa)
        defer { posix_spawn_file_actions_destroy(&fa) }
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))

        var childFDs: [Int32] = []
        var parentFDsToClose: [Int32] = []

        switch mode {
        case .pipes:
            var pin: [Int32] = [0, 0], pout: [Int32] = [0, 0], perr: [Int32] = [0, 0]
            guard pipe(&pin) == 0, pipe(&pout) == 0, pipe(&perr) == 0 else { throw SpawnError(description: "pipe failed") }
            posix_spawn_file_actions_adddup2(&fa, pin[0], 0)
            posix_spawn_file_actions_adddup2(&fa, pout[1], 1)
            posix_spawn_file_actions_adddup2(&fa, perr[1], 2)
            for fd in [pin[0], pin[1], pout[0], pout[1], perr[0], perr[1]] { posix_spawn_file_actions_addclose(&fa, fd) }
            childFDs = [pin[0], pout[1], perr[1]]
            parentFDsToClose = []
            inFD = pin[1]; outFD = pout[0]; errFD = perr[0]
        case .pty(let rows, let cols):
            var master: Int32 = 0, slave: Int32 = 0
            var ws = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
            guard openpty(&master, &slave, nil, nil, &ws) == 0 else { throw SpawnError(description: "openpty failed") }
            posix_spawn_file_actions_adddup2(&fa, slave, 0)
            posix_spawn_file_actions_adddup2(&fa, slave, 1)
            posix_spawn_file_actions_adddup2(&fa, slave, 2)
            posix_spawn_file_actions_addclose(&fa, master)
            posix_spawn_file_actions_addclose(&fa, slave)
            childFDs = [slave]
            inFD = master; outFD = master; errFD = -1
        }
        if let cwd { posix_spawn_file_actions_addchdir_np(&fa, cwd) }

        let argv: [UnsafeMutablePointer<CChar>?] = ([path] + args).map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for p in argv { free(p) }
            for p in envp { free(p) }
        }
        var newPid: pid_t = 0
        let rc = posix_spawn(&newPid, path, &fa, &attr, argv, envp)
        for fd in childFDs { close(fd) }
        for fd in parentFDsToClose { close(fd) }
        guard rc == 0 else {
            for fd in [inFD, outFD, errFD] where fd >= 0 { close(fd) }
            inFD = -1; outFD = -1; errFD = -1
            throw SpawnError(description: "could not start \(path): \(String(cString: strerror(rc)))")
        }
        pid = newPid

        // Readers.
        readersOpen = errFD >= 0 ? 2 : 1
        spawnReader(fd: outFD, isErr: false)
        if errFD >= 0 { spawnReader(fd: errFD, isErr: true) }
        // Waiter.
        let p = newPid
        Thread.detachNewThread { [weak self] in
            var status: Int32 = 0
            while waitpid(p, &status, 0) < 0 && errno == EINTR {}
            self?.lock.lock()
            self?.exited = true
            self?.exitStatus = status
            self?.lock.unlock()
        }
    }

    private func spawnReader(fd: Int32, isErr: Bool) {
        let pty = isPTY
        Thread.detachNewThread { [weak self] in
            var buf = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = read(fd, &buf, buf.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                guard let self else { break }
                self.lock.lock()
                if isErr { self.errBuf.append(buf, count: n) } else { self.outBuf.append(buf, count: n) }
                self.lock.unlock()
            }
            close(fd)
            guard let self else { return }
            self.lock.lock()
            self.readersOpen -= 1
            var extra: Int32 = -1
            if pty {
                if self.inFD == fd { self.inFD = -1 }
            } else if self.readersOpen == 0, self.inFD >= 0 {
                extra = self.inFD; self.inFD = -1
            }
            self.lock.unlock()
            if extra >= 0 { close(extra) }
        }
    }

    // MARK: I/O

    func write(_ s: String) {
        lock.lock(); let fd = inFD; lock.unlock()
        guard fd >= 0, let d = s.data(using: .utf8) else { return }
        d.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: off), raw.count - off)
                if n < 0 { if errno == EINTR { continue }; break }
                off += n
            }
        }
    }

    /// Close stdin (pipe mode only).
    func closeInput() {
        guard !isPTY else { return }
        lock.lock(); let fd = inFD; inFD = -1; lock.unlock()
        if fd >= 0 { close(fd) }
    }

    var stdout: String { lock.lock(); defer { lock.unlock() }; return String(decoding: outBuf, as: UTF8.self) }
    var stderr: String { lock.lock(); defer { lock.unlock() }; return String(decoding: errBuf, as: UTF8.self) }
    var rawOutput: Data { lock.lock(); defer { lock.unlock() }; return outBuf }
    private var openReaders: Int { lock.lock(); defer { lock.unlock() }; return readersOpen }
    var hasExited: Bool { lock.lock(); defer { lock.unlock() }; return exited }
    var status: Int32 {
        lock.lock(); defer { lock.unlock() }
        // WEXITSTATUS
        return (exitStatus >> 8) & 0xFF
    }

    // MARK: lifecycle

    /// Polls until the predicate is true, the child exits, or the timeout hits. Returns true if the predicate fired.
    @discardableResult
    func wait(timeout: TimeInterval, until predicate: ((ChildProcess) -> Bool)? = nil) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let predicate, predicate(self) { return true }
            if hasExited {
                // let the readers drain
                for _ in 0..<10 {
                    if openReaders <= 0 { break }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                if let predicate { return predicate(self) }
                return false
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return false
    }

    /// Terminates the whole process group, politely and then for good.
    func terminateNow() {
        lock.lock()
        let p = pid
        let already = killed
        killed = true
        lock.unlock()
        guard p > 0, !already else { return }
        killpg(p, SIGTERM)
        kill(p, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
            killpg(p, SIGKILL)
            kill(p, SIGKILL)
        }
    }
}

// MARK: - One-shot runner

struct RunResult {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool
    var launchError: String?
}

enum ProcessRunner {
    static func run(_ exe: String, _ args: [String], env: [String: String]? = nil, cwd: String? = nil,
                    input: String? = nil, timeout: TimeInterval) async -> RunResult {
        let child = ChildProcess(path: exe, args: args, env: env ?? BinaryLocator.childEnvironment(), cwd: cwd)
        if let e = child.launchError {
            return RunResult(status: -1, stdout: "", stderr: "", timedOut: false, launchError: e)
        }
        if let input { child.write(input) }
        child.closeInput()
        _ = await child.wait(timeout: timeout)
        let timedOut = !child.hasExited
        if timedOut { child.terminateNow(); try? await Task.sleep(nanoseconds: 150_000_000) }
        return RunResult(status: child.status, stdout: child.stdout, stderr: child.stderr, timedOut: timedOut, launchError: nil)
    }

    /// Runs a shell command line through the login shell (so the user's PATH tweaks apply).
    static func shell(_ command: String, timeout: TimeInterval) async -> RunResult {
        await run("/bin/zsh", ["-lc", command], timeout: timeout)
    }
}

// MARK: - Finding binaries (GUI apps don't inherit the shell PATH)

enum BinaryLocator {
    static var commonDirs: [String] {
        let h = Paths.home
        var dirs = ["\(h)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(h)/.npm-global/bin",
                    "\(h)/.bun/bin", "\(h)/.opencode/bin", "\(h)/.volta/bin", "\(h)/.cargo/bin",
                    "\(h)/.gemini/bin"]  // Antigravity installs `agy` here
        let nvm = "\(h)/.nvm/versions/node"
        if let vs = try? FileManager.default.contentsOfDirectory(atPath: nvm) {
            for v in vs.sorted(by: >) { dirs.append("\(nvm)/\(v)/bin") }
        }
        return dirs
    }

    static func childEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let base = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var seen = Set<String>(); var parts: [String] = []
        for p in commonDirs + base + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"] where !seen.contains(p) {
            seen.insert(p); parts.append(p)
        }
        env["PATH"] = parts.joined(separator: ":")
        env["HOME"] = Paths.home
        return env
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var shellCache: [String: String?] = [:]

    private static func cachedLookup(_ name: String) -> (value: String?, hit: Bool)? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let c = shellCache[name] { return (c, true) }
        return nil
    }
    private static func storeLookup(_ name: String, _ v: String?) {
        cacheLock.lock(); shellCache[name] = v; cacheLock.unlock()
    }

    static func isExecutable(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    /// user override → common dirs → (once per launch) `zsh -lic 'command -v name'`.
    static func find(name: String, override: String?) async -> String? {
        if let o = override?.trimmingCharacters(in: .whitespaces), !o.isEmpty {
            let p = (o as NSString).expandingTildeInPath
            return isExecutable(p) ? p : nil
        }
        guard !name.isEmpty else { return nil }
        if name.contains("/") {
            let p = (name as NSString).expandingTildeInPath
            return isExecutable(p) ? p : nil
        }
        for d in commonDirs {
            let p = "\(d)/\(name)"
            if isExecutable(p) { return p }
        }
        if let cached = cachedLookup(name) { return cached.value }
        let r = await ProcessRunner.run("/bin/zsh", ["-lic", "command -v \(shellQuote(name))"], timeout: 5)
        var found: String?
        if !r.timedOut, r.status == 0 {
            // Interactive shells may print other noise: take the last line that looks like a path.
            found = r.stdout.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
                .last(where: { $0.hasPrefix("/") && isExecutable($0) })
        }
        storeLookup(name, found)
        return found
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
