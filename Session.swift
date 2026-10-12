import Foundation

/// Every CLI round-trip the app makes, per account. Each account runs
/// against its own CLI home (see `HiggsfieldCLI`), so their sessions never
/// trample each other.
final class UsageSession {
    private let store: CreditsStore
    private let files: AccountFiles
    private let installer = CLIInstaller()
    private var clis: [String: HiggsfieldCLI] = [:]

    private var loginCLI: HiggsfieldCLI?
    private var loginAccountID: String?
    private var didCancelSignIn = false
    /// A just-created account whose browser sign-in has not finished. It is
    /// discarded again if the sign-in fails or is cancelled.
    private var pendingAccountID: String?
    private var accountBeforeAdding: String?
    /// Accounts with a status-plus-paging chain or a balance call underway.
    private var activeRefreshes = Set<String>()
    private var balanceRefreshes = Set<String>()

    /// Page size is capped at 100 by the API. A busy day can fill that in
    /// hours, which makes the 7d/30d/All windows collapse onto identical
    /// numbers — so walk the cursor until the history is deep enough to make
    /// the widest window meaningful.
    static let pageSize = 100
    static let targetHistoryDays: Double = 35
    static let maxPages = 12
    static let noticeDuration: TimeInterval = 6

    init(store: CreditsStore, files: AccountFiles) {
        self.store = store
        self.files = files
    }

    private func cli(_ id: String) -> HiggsfieldCLI {
        if let existing = clis[id] { return existing }
        let created = HiggsfieldCLI(home: files.cliHome(for: id))
        clis[id] = created
        return created
    }

    // MARK: - Refresh

    /// The active account gets its full figures; the others only their
    /// balance, which is all the account menu shows.
    func refreshAll() {
        guard let active = store.registry.active else {
            if HiggsfieldCLI.find() == nil {
                store.fail("error.cli_missing")
            } else {
                store.showSignedOut()
            }
            return
        }
        // Mid sign-in the account has no token yet; a refresh would only
        // flash a failure under the waiting card.
        if !(store.isSigningIn && loginAccountID == active.id) {
            refreshActive(active.id)
        }
        for account in store.registry.accounts where account.id != active.id {
            refreshBalance(account.id)
        }
    }

    private func refreshActive(_ id: String) {
        store.isLoading = true
        // One chain per account: a timer tick mid-paging must not start a
        // second one over the same history.
        guard activeRefreshes.insert(id).inserted else { return }
        cli(id).run(["account", "status"]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                // A switch while the call ran makes this answer irrelevant.
                guard self.store.registry.activeID == id else {
                    self.activeRefreshes.remove(id)
                    return
                }
                switch result {
                case .success(let data):
                    guard let status = try? APIDecode.status(from: data) else {
                        self.activeRefreshes.remove(id)
                        self.store.fail("error.invalid_json")
                        return
                    }
                    if self.store.registry.existingAccount(email: status.email, excluding: id) != nil {
                        self.activeRefreshes.remove(id)
                        self.mergeDuplicate(id, email: status.email)
                        return
                    }
                    self.store.apply(status: status)
                    self.fetchTransactionPage(id, cursor: nil, page: 1, collected: [])
                case .failure(let error):
                    self.activeRefreshes.remove(id)
                    self.store.fail(error.localizedDescription)
                }
            }
        }
    }

    private func refreshBalance(_ id: String) {
        guard balanceRefreshes.insert(id).inserted else { return }
        cli(id).run(["account", "status"]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.balanceRefreshes.remove(id)
                guard self.store.registry.index(of: id) != nil else { return }
                switch result {
                case .success(let data):
                    if let status = try? APIDecode.status(from: data) {
                        self.store.registry = self.store.registry.updating(id, status: status, at: Date())
                    }
                case .failure(let error):
                    self.store.registry = self.store.registry.failing(
                        id, message: self.store.localized(error.localizedDescription))
                }
            }
        }
    }

    /// `--cursor` takes whatever the previous page handed back; the API still
    /// treats it as a row offset, but it is passed through opaquely.
    private func fetchTransactionPage(_ id: String, cursor: String?, page: Int, collected: [Transaction]) {
        var args = ["account", "transactions", "--size", "\(Self.pageSize)"]
        if let cursor { args += ["--cursor", cursor] }

        cli(id).run(args) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.store.registry.activeID == id else {
                    self.activeRefreshes.remove(id)
                    return
                }
                guard case .success(let data) = result,
                      let fetched = try? APIDecode.transactionPage(from: data) else {
                    // A failed first page means no fresh breakdown at all; a
                    // failed later page just means less depth than hoped.
                    self.finishTransactions(id, collected, stale: collected.isEmpty)
                    return
                }

                let merged = HistoryMerge.merge(existing: collected, new: fetched.items)
                // Stop on a short page (end of history), on a page that added
                // nothing new (guards against a cursor the API ignores, which
                // would otherwise loop forever), once the history is deep
                // enough, or at the page ceiling.
                let gainedRows = merged.count > collected.count
                let deepEnough = (Aggregation.coverage(merged)?.days ?? 0) >= Self.targetHistoryDays
                // Legacy bare-array responses carry no cursor; paging only
                // continues past full pages, so their offset is page * size.
                let next = fetched.nextCursor ?? "\(page * Self.pageSize)"
                guard fetched.items.count == Self.pageSize,
                      gainedRows,
                      !deepEnough,
                      page < Self.maxPages
                else {
                    self.finishTransactions(id, merged, stale: false)
                    return
                }
                self.fetchTransactionPage(id, cursor: next, page: page + 1, collected: merged)
            }
        }
    }

    private func finishTransactions(_ id: String, _ txs: [Transaction], stale: Bool) {
        activeRefreshes.remove(id)
        store.isLoading = false
        if !txs.isEmpty { store.apply(newTransactions: txs) }
        store.breakdownStale = stale
        store.publishSnapshot()
    }

    // MARK: - Accounts

    /// Signs in the active account again (expired session), or creates the
    /// first account when there is none.
    func signIn() {
        guard let active = store.registry.active else {
            addAccount()
            return
        }
        login(active.id)
    }

    func addAccount() {
        guard !store.isSigningIn else { return }
        let id = store.registry.makeID()
        accountBeforeAdding = store.registry.activeID
        pendingAccountID = id
        store.isAccountMenuOpen = false
        store.registry = store.registry.adding(Account(id: id))
        store.loadActive()
        login(id)
    }

    func switchAccount(to id: String) {
        store.isAccountMenuOpen = false
        guard id != store.registry.activeID, !store.isSigningIn else { return }
        store.registry = store.registry.activating(id)
        store.loadActive()
        refreshActive(id)
    }

    func signOut(_ id: String) {
        store.isAccountMenuOpen = false
        // Signing out an account still mid sign-in is a cancel: the login's
        // completion then drops it and returns to the previous account.
        if id == pendingAccountID, store.isSigningIn {
            cancelSignIn()
            return
        }
        // A re-login of an existing account must not land its token in a
        // home that is about to be deleted.
        if loginAccountID == id { cancelSignIn() }
        let wasActive = store.registry.activeID == id
        discard(id)
        if wasActive {
            store.loadActive()
            refreshAll()
        }
    }

    /// Owning the OAuth process here is the whole point: run from a terminal,
    /// `auth login` dies with the terminal before the callback lands.
    private func login(_ id: String) {
        guard !store.isSigningIn else { return }
        store.isSigningIn = true
        store.errorMessage = nil
        didCancelSignIn = false
        let runner = cli(id)
        loginCLI = runner
        loginAccountID = id
        runner.login { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.isSigningIn = false
                self.loginCLI = nil
                self.loginAccountID = nil
                switch result {
                case .success:
                    // A cancel that raced the browser callback lost; the
                    // flag must not swallow the next real failure.
                    self.didCancelSignIn = false
                    if self.pendingAccountID == id { self.pendingAccountID = nil }
                    self.refreshAll()
                case .failure(let error):
                    // Cancelling terminates the process, which reports
                    // failure — not worth an error box.
                    let cancelled = self.didCancelSignIn
                    self.didCancelSignIn = false
                    if self.pendingAccountID == id { self.abandonPendingAccount() }
                    guard !cancelled else { return }
                    let raw = error.localizedDescription
                    if raw == "error.cli_missing" {
                        self.store.fail(raw)
                    } else {
                        self.store.errorMessage = self.store.localized(raw)
                    }
                }
            }
        }
    }

    func cancelSignIn() {
        guard store.isSigningIn else { return }
        didCancelSignIn = true
        // The login completion then runs with a failure and cleans up.
        loginCLI?.cancelLogin()
    }

    /// An account added twice — the browser was still signed in to one that
    /// is already connected — collapses into the existing entry. The new
    /// sign-in is the fresher session (the old one expiring is often why the
    /// account was added again), so the existing entry takes it over.
    private func mergeDuplicate(_ id: String, email: String) {
        guard let existing = store.registry.existingAccount(email: email, excluding: id) else { return }
        // Nothing runs against the new home right now — its status call just
        // returned — so it can be moved out of the way synchronously.
        let staged = files.supportDir.appendingPathComponent("staged-\(id)", isDirectory: true)
        if (try? FileManager.default.moveItem(at: files.cliHome(for: id), to: staged)) != nil {
            cli(existing.id).adoptSession(from: staged)
        }
        discard(id)
        store.registry = store.registry.activating(existing.id)
        store.loadActive()
        showNotice(store.t("account.duplicate", store.label(for: existing)))
        // Queued behind the session hand-over on that account's CLI queue.
        refreshActive(existing.id)
    }

    private func abandonPendingAccount() {
        guard let id = pendingAccountID else { return }
        pendingAccountID = nil
        discard(id)
        if let previous = accountBeforeAdding, store.registry.index(of: previous) != nil {
            store.registry = store.registry.activating(previous)
        }
        accountBeforeAdding = nil
        store.loadActive()
        refreshAll()
    }

    private func discard(_ id: String) {
        // Retire first: queued commands then never run, and a command already
        // in flight cannot leave a rotated token behind in the deleted home.
        clis[id]?.retire()
        clis[id] = nil
        files.removeData(for: id)
        activeRefreshes.remove(id)
        balanceRefreshes.remove(id)
        if pendingAccountID == id { pendingAccountID = nil }
        if accountBeforeAdding == id { accountBeforeAdding = nil }
        store.registry = store.registry.removing(id)
    }

    private func showNotice(_ text: String) {
        store.notice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.noticeDuration) { [weak self] in
            guard let self, self.store.notice == text else { return }
            self.store.notice = nil
        }
    }

    // MARK: - Workspace

    /// Resolves "No workspace selected" in as few clicks as the account
    /// allows: one workspace is chosen outright, several are offered as a
    /// list, and an account with none falls back to the personal context.
    func chooseWorkspace() {
        guard let id = store.registry.activeID, !store.isWorkspaceBusy else { return }
        store.isWorkspaceBusy = true
        store.workspaceError = nil
        cli(id).listWorkspaces { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.store.registry.activeID == id else { return }
                switch result {
                case .success(let list) where list.count == 1:
                    self.pickWorkspace(list[0])
                case .success(let list) where list.isEmpty:
                    self.applyPersonalAccount(id)
                case .success(let list):
                    self.store.isWorkspaceBusy = false
                    self.store.workspaces = list
                case .failure(let error):
                    self.store.isWorkspaceBusy = false
                    self.store.workspaceError = self.store.localized(error.localizedDescription)
                }
            }
        }
    }

    func pickWorkspace(_ workspace: Workspace) {
        guard let id = store.registry.activeID else { return }
        store.isWorkspaceBusy = true
        store.workspaceError = nil
        cli(id).selectWorkspace(id: workspace.id) { [weak self] result in
            DispatchQueue.main.async {
                // Switched away meanwhile: this answer belongs to another account.
                guard let self, self.store.registry.activeID == id else { return }
                self.store.isWorkspaceBusy = false
                switch result {
                case .success:
                    // The refresh clears needsWorkspace, which removes the card.
                    self.store.workspaces = []
                    self.refreshAll()
                case .failure(let error):
                    self.store.workspaceError = self.store.localized(error.localizedDescription)
                }
            }
        }
    }

    private func applyPersonalAccount(_ id: String) {
        cli(id).usePersonalAccount { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.store.registry.activeID == id else { return }
                self.store.isWorkspaceBusy = false
                switch result {
                case .success: self.refreshAll()
                case .failure(let error): self.store.workspaceError = self.store.localized(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - CLI install

    /// On success the refresh clears `needsCLI`, which removes the card.
    func installCLI() {
        guard !store.isInstallingCLI else { return }
        store.isInstallingCLI = true
        store.cliIssue = nil
        installer.install { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.isInstallingCLI = false
                switch outcome {
                case .installed:
                    self.store.needsCLI = false
                    self.refreshAll()
                case .nodeMissing:
                    self.store.cliIssue = .nodeMissing
                case .failed(.needsPrivileges):
                    self.store.cliIssue = .needsPrivileges
                case .failed(.offline):
                    self.store.cliIssue = .offline
                case .failed(.other(let msg)):
                    self.store.cliIssue = .other(msg)
                }
            }
        }
    }
}
