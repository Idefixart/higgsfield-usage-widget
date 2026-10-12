import Foundation

/// Finds node-based binaries for a GUI app, which inherits launchd's PATH and
/// therefore sees none of the Homebrew or version-manager prefixes a shell
/// would. Hits are cached because lookups run on every refresh; misses are not,
/// so installing the CLI in a terminal is picked up without a restart.
enum NodeToolchain {
    private static var cache: [String: String] = [:]
    /// Lookups run from the main thread and from CLI queues alike.
    private static let lock = NSLock()

    /// npm can be pointed at any global prefix (`npm config set prefix`), which
    /// no fixed list can predict — so after an install we ask npm where it put
    /// things and remember that directory across launches.
    static var learnedBinDirectory: String? {
        get { UserDefaults.standard.string(forKey: "npmGlobalBin") }
        set { UserDefaults.standard.set(newValue, forKey: "npmGlobalBin") }
    }

    static func locate(_ tool: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        if let hit = cache[tool], fm.isExecutableFile(atPath: hit) { return hit }
        let hit = searchDirectories()
            .lazy
            .map { "\($0)/\(tool)" }
            .first { fm.isExecutableFile(atPath: $0) }
        // Assigning nil removes the key, so only hits stay cached.
        cache[tool] = hit
        return hit
    }

    static func forgetCachedPaths() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    private static func searchDirectories() -> [String] {
        let fm = FileManager.default
        var dirs = CLIInstall.binDirectories(home: fm.homeDirectoryForCurrentUser.path) { root in
            (try? fm.contentsOfDirectory(atPath: root)) ?? []
        }
        if let learned = learnedBinDirectory { dirs.insert(learned, at: 0) }
        return dirs
    }

    /// PATH for spawning node-based tools: the directory node actually lives in
    /// first, since a CLI resolved under nvm cannot run against a PATH that
    /// only knows Homebrew.
    static func searchPath(base: String?) -> String {
        var dirs: [String] = []
        if let node = locate("node") {
            dirs.append((node as NSString).deletingLastPathComponent)
        }
        if let learned = learnedBinDirectory { dirs.append(learned) }
        dirs += CLIInstall.systemBinDirectories
        dirs.append(base ?? "/usr/bin:/bin")
        return dirs.joined(separator: ":")
    }
}

/// The `higgsfield` CLI, run against one account's private home.
///
/// The CLI derives its credential path from `$HOME` and rotates the refresh
/// token on every use. Two parties sharing one credentials file — two
/// accounts, or the app and a terminal — would keep invalidating each other,
/// after which the CLI deletes the file outright. So every account gets its
/// own home and nothing here ever touches the user's real one.
final class HiggsfieldCLI {
    let home: URL

    /// Every command for this account runs here, one at a time. When the
    /// CLI renews its session it rotates the refresh token; two processes
    /// doing that at once leave one holding a dead token, and the CLI then
    /// deletes the credentials outright.
    private let queue: DispatchQueue
    /// Touched on `queue` only.
    private var isRetired = false

    init(home: URL) {
        self.home = home
        self.queue = DispatchQueue(label: "higgsfield.cli.\(home.lastPathComponent)")
    }

    /// Ends this account's CLI for good: queued commands fail without
    /// running, and once any in-flight one has exited the home is deleted
    /// again — a process already running at sign-out may have written a
    /// rotated token back into it.
    func retire() {
        queue.async { [self] in
            isRetired = true
            try? FileManager.default.removeItem(at: home)
        }
    }

    /// Replaces this account's session with a fresher one staged elsewhere
    /// (an account signed in twice), after any in-flight command has exited.
    func adoptSession(from staged: URL) {
        queue.async { [home] in
            let fm = FileManager.default
            try? fm.removeItem(at: home)
            try? fm.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.moveItem(at: staged, to: home)
        }
    }

    static func find() -> String? {
        NodeToolchain.locate("higgsfield")
    }

    enum CLIError: LocalizedError {
        case missing
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .missing: return "error.cli_missing"
            case .failed(let msg): return msg
            }
        }
    }

    // MARK: Sign-in

    /// `auth login` opens a browser and blocks until the OAuth loopback
    /// callback arrives. Run from a terminal, closing that terminal sends
    /// SIGHUP and the token is never written. Owning the process here avoids
    /// that: the app outlives the browser round-trip.
    private var loginProcess: Process?
    var isLoggingIn: Bool { loginProcess?.isRunning ?? false }

    /// Fails the login after this long so a closed browser tab cannot leave
    /// the UI spinning forever.
    static let loginTimeout: TimeInterval = 300

    func login(completion: @escaping (Result<Void, Error>) -> Void) {
        guard !isLoggingIn else { return }
        guard let bin = Self.find() else {
            completion(.failure(CLIError.missing))
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["auth", "login", "--no-color"]
        p.environment = environment()
        let err = Pipe()
        p.standardOutput = Pipe()
        p.standardError = err
        do {
            try p.run()
        } catch {
            completion(.failure(error))
            return
        }
        loginProcess = p

        let deadline = DispatchTime.now() + Self.loginTimeout
        DispatchQueue.global().asyncAfter(deadline: deadline) { [weak p] in
            guard let p, p.isRunning else { return }
            p.terminate()
        }

        DispatchQueue.global().async { [weak self] in
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            self?.loginProcess = nil
            if p.terminationStatus == 0 {
                completion(.success(()))
                return
            }
            let msg = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            completion(.failure(CLIError.failed(msg.isEmpty ? "error.login_failed" : msg)))
        }
    }

    func cancelLogin() {
        loginProcess?.terminate()
        loginProcess = nil
    }

    private func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = NodeToolchain.searchPath(base: env["PATH"])
        let configDir = home.appendingPathComponent(".config/higgsfield", isDirectory: true)
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        env["HOME"] = home.path
        return env
    }

    // MARK: Workspace selection

    /// Credits are billed per workspace, so the CLI refuses `account status`
    /// until one is picked. A freshly added account arrives with nothing
    /// selected.
    func listWorkspaces(completion: @escaping (Result<[Workspace], Error>) -> Void) {
        run(["workspace", "list"]) { result in
            completion(result.flatMap { data in
                Result { try WorkspaceState.list(from: data) }
            })
        }
    }

    /// `set` and `unset` answer with a confirmation line rather than JSON, so
    /// only the exit status carries meaning.
    func selectWorkspace(id: String, completion: @escaping (Result<Void, Error>) -> Void) {
        run(["workspace", "set", id]) { completion($0.map { _ in () }) }
    }

    /// Clears the selection, which bills against the personal account — the
    /// CLI's own suggested remedy for accounts that have no workspace.
    func usePersonalAccount(completion: @escaping (Result<Void, Error>) -> Void) {
        run(["workspace", "unset"]) { completion($0.map { _ in () }) }
    }

    // MARK: Commands

    /// Runs `higgsfield <args> --json --no-color` off the main thread.
    /// Completion fires on a background queue — callers hop to main.
    func run(_ args: [String], completion: @escaping (Result<Data, Error>) -> Void) {
        guard let bin = Self.find() else {
            completion(.failure(CLIError.missing))
            return
        }
        queue.async { [self] in
            guard !isRetired else {
                completion(.failure(CLIError.failed("error.auth")))
                return
            }
            let env = environment()
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args + ["--json", "--no-color"]
            p.environment = env
            let out = Pipe()
            let err = Pipe()
            p.standardOutput = out
            p.standardError = err
            do {
                try p.run()
            } catch {
                completion(.failure(error))
                return
            }
            // Read to EOF BEFORE waitUntilExit — the reverse order can deadlock
            // once output exceeds the 64 KB pipe buffer.
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                // The CLI reports failures on stderr, but falling back to
                // stdout costs nothing and matters: the message decides which
                // recovery card is shown, and an empty one would route every
                // failure to the sign-in card.
                let streams = [errData, data].compactMap {
                    String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let msg = streams.first { !$0.isEmpty } ?? ""
                completion(.failure(CLIError.failed(msg.isEmpty ? "error.auth" : msg)))
                return
            }
            completion(.success(data))
        }
    }
}

/// One-click `npm install -g @higgsfield/cli`. Unlike CLI calls this keeps
/// the real `$HOME`, so npm honours the user's own registry config and cache.
final class CLIInstaller {
    enum Outcome: Equatable {
        case installed
        /// No npm on the machine at all, so there is nothing to install with.
        case nodeMissing
        case failed(CLIInstall.Failure)
    }

    private var process: Process?
    var isInstalling: Bool { process?.isRunning ?? false }

    /// A cold npm install of a scoped package runs well under a minute; past
    /// that it is hanging on a stalled registry connection.
    static let timeout: TimeInterval = 240

    func install(completion: @escaping (Outcome) -> Void) {
        guard !isInstalling else { return }
        guard let npm = NodeToolchain.locate("npm") else {
            completion(.nodeMissing)
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: npm)
        p.arguments = CLIInstall.installArguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = NodeToolchain.searchPath(base: env["PATH"])
        p.environment = env
        let err = Pipe()
        p.standardOutput = Pipe()
        p.standardError = err
        do {
            try p.run()
        } catch {
            completion(.failed(.other(error.localizedDescription)))
            return
        }
        process = p

        let deadline = DispatchTime.now() + Self.timeout
        DispatchQueue.global().asyncAfter(deadline: deadline) { [weak p] in
            guard let p, p.isRunning else { return }
            p.terminate()
        }

        DispatchQueue.global().async { [weak self] in
            // Read to EOF before waiting — npm is chatty enough to fill the pipe.
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            self?.process = nil
            let stderr = String(data: errData, encoding: .utf8) ?? ""

            guard p.terminationStatus == 0 else {
                completion(.failed(CLIInstall.classify(stderr)))
                return
            }
            NodeToolchain.forgetCachedPaths()
            if HiggsfieldCLI.find() != nil {
                completion(.installed)
                return
            }
            // Installed, but into no directory we search: a custom prefix.
            // Ask npm and remember the answer.
            NodeToolchain.learnedBinDirectory = Self.npmGlobalBin(npm: npm, env: env)
            NodeToolchain.forgetCachedPaths()
            completion(HiggsfieldCLI.find() != nil ? .installed : .failed(.other(CLIInstall.summarize(stderr))))
        }
    }

    /// `npm prefix -g` prints the global prefix; binaries land in its `bin`.
    private static func npmGlobalBin(npm: String, env: [String: String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: npm)
        p.arguments = ["prefix", "-g"]
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let prefix = String(data: data, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !prefix.isEmpty
        else { return nil }
        return "\(prefix)/bin"
    }
}
