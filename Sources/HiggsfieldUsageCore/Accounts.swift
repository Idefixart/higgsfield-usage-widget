import Foundation

// MARK: - Model

/// One Higgsfield login the app tracks. Everything but the id is a cache of
/// that account's last `account status`, so the chip menu can show balances
/// for accounts that are not the active one.
public struct Account: Codable, Equatable, Identifiable {
    public let id: String
    public var email: String?
    public var plan: String?
    public var lastCredits: Double?
    public var lastUpdated: Date?
    public var lastError: String?

    public init(id: String, email: String? = nil, plan: String? = nil,
                lastCredits: Double? = nil, lastUpdated: Date? = nil, lastError: String? = nil) {
        self.id = id
        self.email = email
        self.plan = plan
        self.lastCredits = lastCredits
        self.lastUpdated = lastUpdated
        self.lastError = lastError
    }

    /// The part before "@" — what tells one person's accounts apart in a
    /// narrow chip. Nil until the first status call has named the account.
    public var shortEmail: String? {
        guard let email, !email.isEmpty else { return nil }
        return email.split(separator: "@", maxSplits: 1).first.map(String.init) ?? email
    }
}

/// The tracked accounts and which one is active. Every transition returns a
/// new registry, so a caller can never leave it half-changed.
public struct AccountRegistry: Codable, Equatable {
    public private(set) var accounts: [Account]
    public private(set) var activeID: String?

    public init(accounts: [Account] = [], activeID: String? = nil) {
        self.accounts = accounts
        self.activeID = activeID
    }

    public var active: Account? { accounts.first { $0.id == activeID } }

    public func index(of id: String) -> Int? { accounts.firstIndex { $0.id == id } }

    /// Appends the account. Without `activate` the current one stays active —
    /// unless there is none, since a registry with accounts but no active
    /// one would show nothing.
    public func adding(_ account: Account, activate: Bool = true) -> AccountRegistry {
        guard index(of: account.id) == nil else { return activate ? activating(account.id) : self }
        return AccountRegistry(accounts: accounts + [account],
                               activeID: activate ? account.id : (activeID ?? account.id))
    }

    /// Removing the active account hands over to the first remaining one.
    public func removing(_ id: String) -> AccountRegistry {
        let rest = accounts.filter { $0.id != id }
        return AccountRegistry(accounts: rest, activeID: activeID == id ? rest.first?.id : activeID)
    }

    public func activating(_ id: String) -> AccountRegistry {
        guard index(of: id) != nil else { return self }
        return AccountRegistry(accounts: accounts, activeID: id)
    }

    public func updating(_ id: String, status: AccountStatus, at date: Date) -> AccountRegistry {
        mapping(id) { account in
            var copy = account
            copy.email = status.email
            copy.plan = status.subscriptionPlanType
            copy.lastCredits = status.credits
            copy.lastUpdated = date
            copy.lastError = nil
            return copy
        }
    }

    public func failing(_ id: String, message: String) -> AccountRegistry {
        mapping(id) { account in
            var copy = account
            copy.lastError = message
            return copy
        }
    }

    /// Another account already signed in as `email`. Compared without case,
    /// since the CLI echoes whatever case the account was created with.
    public func existingAccount(email: String, excluding id: String) -> Account? {
        let needle = email.lowercased()
        return accounts.first { $0.id != id && $0.email?.lowercased() == needle }
    }

    /// Short, filesystem-safe and unused in this registry.
    public func makeID(_ generate: () -> String = { UUID().uuidString }) -> String {
        while true {
            let candidate = String(generate().lowercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
            if !candidate.isEmpty && index(of: candidate) == nil { return candidate }
        }
    }

    private func mapping(_ id: String, _ transform: (Account) -> Account) -> AccountRegistry {
        AccountRegistry(accounts: accounts.map { $0.id == id ? transform($0) : $0 }, activeID: activeID)
    }
}

// MARK: - Storage

/// Where each account keeps its CLI session and its history. Sessions live
/// apart because the CLI rotates its refresh token on every use: two
/// accounts — or the app and a terminal — sharing one credentials file would
/// keep signing each other out.
public struct AccountFiles {
    public let configDir: URL
    public let supportDir: URL

    public init(configDir: URL = AccountFiles.defaultConfigDir, supportDir: URL = AccountFiles.defaultSupportDir) {
        self.configDir = configDir
        self.supportDir = supportDir
    }

    public static var defaultConfigDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".higgsfield-usage-widget", isDirectory: true)
    }

    public static var defaultSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("HiggsfieldUsage", isDirectory: true)
    }

    public var registryURL: URL { configDir.appendingPathComponent("accounts.json") }
    public var corruptRegistryURL: URL { configDir.appendingPathComponent("accounts.json.corrupt") }
    public var accountsRoot: URL { supportDir.appendingPathComponent("accounts", isDirectory: true) }

    public func cliHome(for id: String) -> URL { accountsRoot.appendingPathComponent(id, isDirectory: true) }

    public func historyDir(for id: String) -> URL {
        configDir.appendingPathComponent("accounts", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }

    // The single-account layout from before accounts existed.
    public var legacyCLIHome: URL { supportDir.appendingPathComponent("cli-home", isDirectory: true) }
    public var legacyTransactions: URL { configDir.appendingPathComponent("transactions.json") }
    public var legacyBalance: URL { configDir.appendingPathComponent("balance-history.json") }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Nil when there is no registry yet. A registry that no longer decodes
    /// is moved aside rather than deleted: nothing is lost, and the app still
    /// starts instead of failing on it every launch.
    public func load() -> AccountRegistry? {
        guard let data = try? Data(contentsOf: registryURL) else { return nil }
        if let registry = try? Self.decoder.decode(AccountRegistry.self, from: data) { return registry }
        let fm = FileManager.default
        try? fm.removeItem(at: corruptRegistryURL)
        try? fm.moveItem(at: registryURL, to: corruptRegistryURL)
        return nil
    }

    public func save(_ registry: AccountRegistry) {
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        guard let data = try? Self.encoder.encode(registry) else { return }
        try? data.write(to: registryURL, options: .atomic)
    }

    /// Signing out deletes the session and the history: the CLI's own
    /// `auth logout` does no more than delete the token file either.
    public func removeData(for id: String) {
        try? FileManager.default.removeItem(at: cliHome(for: id))
        try? FileManager.default.removeItem(at: historyDir(for: id))
    }
}

// MARK: - Bootstrap

public struct FileMove: Equatable {
    public let from: URL
    public let to: URL

    public init(from: URL, to: URL) {
        self.from = from
        self.to = to
    }
}

public enum AccountBootstrap {
    /// Moves that turn the legacy single-account layout into account `id`.
    /// Empty when there is no legacy session to carry over.
    public static func migrationMoves(files: AccountFiles, id: String, exists: (URL) -> Bool) -> [FileMove] {
        guard exists(files.legacyCLIHome) else { return [] }
        var moves = [FileMove(from: files.legacyCLIHome, to: files.cliHome(for: id))]
        let history = files.historyDir(for: id)
        for file in [files.legacyTransactions, files.legacyBalance] where exists(file) {
            moves.append(FileMove(from: file, to: history.appendingPathComponent(file.lastPathComponent)))
        }
        return moves
    }

    /// The registry to start with, in order of preference: the saved one;
    /// the legacy session migrated into a first account (so upgrading needs
    /// no new sign-in); account folders found on disk without a registry;
    /// otherwise empty.
    public static func loadOrMigrate(files: AccountFiles,
                                     makeID: (AccountRegistry) -> String = { $0.makeID() }) -> AccountRegistry {
        if let saved = files.load() { return saved }
        let fm = FileManager.default

        let id = makeID(AccountRegistry())
        let moves = migrationMoves(files: files, id: id) { fm.fileExists(atPath: $0.path) }
        if let home = moves.first {
            // The session is what matters. If it cannot move, save nothing:
            // a saved registry would stop the migration from ever being
            // retried, stranding the legacy session.
            try? fm.createDirectory(at: home.to.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? fm.moveItem(at: home.from, to: home.to)) != nil else { return AccountRegistry() }
            for move in moves.dropFirst() {
                try? fm.createDirectory(at: move.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.moveItem(at: move.from, to: move.to)
            }
            let registry = AccountRegistry().adding(Account(id: id))
            files.save(registry)
            return registry
        }

        let orphans = ((try? fm.contentsOfDirectory(atPath: files.accountsRoot.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
        guard !orphans.isEmpty else { return AccountRegistry() }
        let adopted = orphans.reduce(AccountRegistry()) { $0.adding(Account(id: $1), activate: false) }
        files.save(adopted)
        return adopted
    }

    /// Whether the CLI ever stored a session in this account's home.
    public static func hasSession(_ id: String, files: AccountFiles) -> Bool {
        let credentials = files.cliHome(for: id).appendingPathComponent(".config/higgsfield/credentials.json")
        return FileManager.default.fileExists(atPath: credentials.path)
    }

    /// Drops accounts whose browser sign-in never finished — the app quit
    /// mid sign-in, say. They have no email yet and no session; left in
    /// place they would greet the next launch as a phantom account. A
    /// migrated account has no email yet either, but it has a session.
    public static func droppingUnfinished(_ registry: AccountRegistry, files: AccountFiles,
                                          hasSession: (String) -> Bool) -> AccountRegistry {
        registry.accounts
            .filter { $0.email == nil && !hasSession($0.id) }
            .reduce(registry) { kept, account in
                files.removeData(for: account.id)
                return kept.removing(account.id)
            }
    }
}
