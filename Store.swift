import SwiftUI
import Combine
import WidgetKit

/// Observable state: the account registry plus every figure for the active
/// account. Mutated on the main queue only.
final class CreditsStore: ObservableObject {
    // MARK: Accounts
    @Published var registry = AccountRegistry() {
        didSet { if registry != oldValue { accountFiles.save(registry) } }
    }
    @Published var isAccountMenuOpen = false
    /// A short confirmation such as "already connected".
    @Published var notice: String?

    // MARK: Active account
    @Published var credits: Double?
    @Published var plan = ""
    @Published var email = ""
    @Published var transactions: [Transaction] = []
    @Published var balancePoints: [BalancePoint] = []
    @Published var window: StatsWindow = .days7 {
        didSet { if window != oldValue { persistWindow() } }
    }
    @Published var lastUpdated: Date?
    @Published var isStale = true
    @Published var breakdownStale = false
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var needsAuth = false
    @Published var isSigningIn = false
    @Published var needsCLI = false
    @Published var isInstallingCLI = false
    @Published var cliIssue: CLIIssue?
    @Published var needsWorkspace = false
    @Published var workspaces: [Workspace] = []
    @Published var isWorkspaceBusy = false
    @Published var workspaceError: String?
    @Published var language: Lang = .en

    /// A failed install attempt, in the shape the card renders. Separate from
    /// `errorMessage` because each case has its own remedy, not just text.
    enum CLIIssue: Equatable {
        case nodeMissing
        case needsPrivileges
        case offline
        case other(String)
    }

    var config = AppConfig.load() {
        didSet { language = Lang(rawValue: config.language) ?? .en }
    }
    let accountFiles: AccountFiles
    private var history: HistoryFiles?

    init(accountFiles: AccountFiles = AccountFiles()) {
        self.accountFiles = accountFiles
    }

    // MARK: Text

    func t(_ key: String, _ args: CVarArg...) -> String {
        let template = L10n.strings[key]?[language] ?? L10n.strings[key]?[.en] ?? key
        if args.isEmpty { return template }
        return String(format: template, arguments: args)
    }

    /// CLI errors arrive either as l10n keys or as raw CLI text.
    func localized(_ raw: String) -> String {
        L10n.strings[raw] != nil ? t(raw) : raw
    }

    var locale: Locale { Locale(identifier: language.localeIdentifier) }

    func relativeTime(_ date: Date, now: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = .short
        f.dateTimeStyle = .named
        return f.localizedString(for: date, relativeTo: now)
    }

    // MARK: Accounts, derived

    func label(for account: Account) -> String {
        account.shortEmail ?? t("account.fallback", (registry.index(of: account.id) ?? 0) + 1)
    }

    func initial(for account: Account) -> String {
        String(label(for: account).prefix(1)).uppercased()
    }

    var activeLabel: String { registry.active.map(label(for:)) ?? t("auth.title") }
    var activeInitial: String { registry.active.map(initial(for:)) ?? "?" }

    // MARK: Figures, derived

    var breakdown: [ModelStat] { Aggregation.modelBreakdown(transactions, window: window) }
    var todaySpent: Double { Metrics.spentToday(transactions) }
    var weekSpent: Double { Metrics.spentLastWeek(transactions) }

    var runwayDays: Double? {
        credits.flatMap { Metrics.runwayDays(credits: $0, transactions: transactions) }
    }

    var ringFraction: Double {
        credits.map { Metrics.ringFraction(credits: $0, transactions: transactions, balances: balancePoints) } ?? 0
    }

    var runwayText: String {
        switch CreditFormat.runway(runwayDays) {
        case .unknown: return "—"
        case .underOneDay: return t("runway.under_day")
        case .days(let n): return t(n == 1 ? "runway.day" : "runway.days", n)
        case .overMonth: return t("runway.over", CreditFormat.runwayCap)
        }
    }

    var ringCaption: String {
        plan.isEmpty ? t("label.credits") : "\(t("label.credits")) · \(plan.capitalized)"
    }

    /// Shown when the selected window reaches further back than the data does,
    /// which is why 7d/30d/All can read identically on a fresh install.
    var coverageNote: String? {
        guard let c = Aggregation.coverage(transactions), c.isTruncated(for: window) else { return nil }
        let f = DateFormatter()
        f.locale = locale
        f.dateFormat = c.days < 1 ? "HH:mm" : "d. MMM"
        // "All" is by definition as long as the history, so it only says
        // where that starts; the fixed windows say they are cut short.
        return t(window == .all ? "label.coverage_all" : "label.coverage", f.string(from: c.oldest))
    }

    var menuBarTitle: String {
        guard let c = credits else { return " –" }
        return " \(Int(c.rounded()))"
    }

    var isLow: Bool {
        guard let c = credits else { return false }
        return c < config.warnBelowCredits
    }

    func windowLabel(_ w: StatsWindow) -> String {
        switch w {
        case .days7: return t("window.7d")
        case .days30: return t("window.30d")
        case .all: return t("window.all")
        }
    }

    // MARK: State transitions

    /// Points every per-account field at the active account, showing its
    /// cached figures at once (marked stale) while the refresh runs.
    func loadActive() {
        credits = nil
        plan = ""
        email = ""
        transactions = []
        balancePoints = []
        lastUpdated = nil
        isStale = true
        breakdownStale = false
        isLoading = false
        errorMessage = nil
        needsAuth = false
        needsWorkspace = false
        workspaces = []
        workspaceError = nil
        isWorkspaceBusy = false

        guard let account = registry.active else {
            history = nil
            needsAuth = true
            publishSnapshot(error: t("auth.title"))
            return
        }
        let files = HistoryFiles(dir: accountFiles.historyDir(for: account.id))
        history = files
        transactions = files.loadTransactions()
        balancePoints = files.loadBalance()
        credits = balancePoints.last?.credits ?? account.lastCredits
        lastUpdated = balancePoints.last?.timestamp ?? account.lastUpdated
        plan = account.plan ?? ""
        email = account.email ?? ""
    }

    func showSignedOut() {
        isLoading = false
        needsAuth = true
    }

    func apply(status: AccountStatus) {
        credits = status.credits
        plan = status.subscriptionPlanType
        email = status.email
        lastUpdated = Date()
        isStale = false
        errorMessage = nil
        needsAuth = false
        needsCLI = false
        cliIssue = nil
        needsWorkspace = false
        workspaceError = nil
        if let id = registry.activeID {
            registry = registry.updating(id, status: status, at: Date())
        }
        let pts = BalanceHistory.appendPrune(
            balancePoints,
            adding: BalancePoint(timestamp: Date(), credits: status.credits))
        balancePoints = pts
        history?.saveBalance(pts)
    }

    func apply(newTransactions: [Transaction]) {
        let merged = HistoryMerge.merge(existing: transactions, new: newTransactions)
        transactions = merged
        history?.saveTransactions(merged)
    }

    func fail(_ message: String) {
        isLoading = false
        isStale = true
        let msg = localized(message)
        // A missing CLI, an unselected workspace and an auth failure are all
        // recoverable in-app, via their own buttons — so each gets its own UI
        // state instead of a generic error box the user cannot act on.
        needsCLI = message == "error.cli_missing"
        needsWorkspace = !needsCLI && WorkspaceState.isMissingSelection(message)
        needsAuth = !needsCLI && !needsWorkspace && AuthState.isAuthFailure(message)
        errorMessage = (needsCLI || needsWorkspace || needsAuth) ? nil : msg
        if let id = registry.activeID {
            registry = registry.failing(id, message: msg)
        }
        publishSnapshot(error: msg)
    }

    // MARK: Widget snapshot

    func publishSnapshot(error: String? = nil) {
        // Nothing to say yet (launch, before the first figures load): keep the
        // last good snapshot instead of flashing 0 credits on the desktop.
        guard credits != nil || error != nil else { return }
        let top = breakdown.prefix(3).map {
            CreditsSnapshot.Model(name: $0.name, credits: $0.creditsSpent, generations: $0.generations)
        }
        let hasFigures = credits != nil
        let snap = CreditsSnapshot(
            credits: credits ?? 0,
            plan: plan,
            topModels: Array(top),
            windowLabel: windowLabel(window),
            warnBelow: config.warnBelowCredits,
            updatedAt: lastUpdated ?? Date(),
            error: error,
            todaySpent: hasFigures ? todaySpent : nil,
            runwayDays: runwayDays,
            ringFraction: hasFigures ? ringFraction : nil,
            accountLabel: registry.active.map(label(for:)))
        SharedStore.write(snap)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func persistWindow() {
        config.statsWindow = window.rawValue
        config.save()
        publishSnapshot()
    }
}
