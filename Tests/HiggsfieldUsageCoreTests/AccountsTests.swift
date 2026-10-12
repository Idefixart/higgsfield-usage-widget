import XCTest
@testable import HiggsfieldUsageCore

final class AccountRegistryTests: XCTestCase {
    private let status = AccountStatus(email: "Renelt@Example.com", credits: 11.78, subscriptionPlanType: "creator")
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    func testAddingActivatesByDefault() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b"))
        XCTAssertEqual(r.accounts.map(\.id), ["a", "b"])
        XCTAssertEqual(r.activeID, "b")
    }

    func testAddingWithoutActivationKeepsCurrent() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b"), activate: false)
        XCTAssertEqual(r.activeID, "a")
    }

    func testFirstAccountBecomesActiveEvenWithoutActivation() {
        XCTAssertEqual(AccountRegistry().adding(Account(id: "a"), activate: false).activeID, "a")
    }

    func testAddingExistingIDDoesNotDuplicate() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "a"))
        XCTAssertEqual(r.accounts.count, 1)
    }

    func testRemovingActiveFallsBackToFirstRemaining() {
        let r = AccountRegistry()
            .adding(Account(id: "a")).adding(Account(id: "b")).adding(Account(id: "c"))
            .removing("c")
        XCTAssertEqual(r.accounts.map(\.id), ["a", "b"])
        XCTAssertEqual(r.activeID, "a")
    }

    func testRemovingInactiveKeepsActive() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b")).removing("a")
        XCTAssertEqual(r.activeID, "b")
    }

    func testRemovingLastLeavesNoActive() {
        let r = AccountRegistry().adding(Account(id: "a")).removing("a")
        XCTAssertTrue(r.accounts.isEmpty)
        XCTAssertNil(r.activeID)
        XCTAssertNil(r.active)
    }

    func testActivatingUnknownIsNoOp() {
        let r = AccountRegistry().adding(Account(id: "a"))
        XCTAssertEqual(r.activating("zzz"), r)
    }

    func testUpdatingStoresStatusAndClearsError() throws {
        let r = AccountRegistry().adding(Account(id: "a"))
            .failing("a", message: "boom")
            .updating("a", status: status, at: date)
        let a = try XCTUnwrap(r.active)
        XCTAssertEqual(a.email, "Renelt@Example.com")
        XCTAssertEqual(a.plan, "creator")
        XCTAssertEqual(a.lastCredits, 11.78)
        XCTAssertEqual(a.lastUpdated, date)
        XCTAssertNil(a.lastError)
    }

    func testFailingRecordsMessageOnlyOnThatAccount() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b")).failing("a", message: "boom")
        XCTAssertEqual(r.accounts[0].lastError, "boom")
        XCTAssertNil(r.accounts[1].lastError)
    }

    func testExistingAccountMatchesEmailCaseInsensitively() {
        let r = AccountRegistry()
            .adding(Account(id: "a", email: "renelt@example.com"))
            .adding(Account(id: "b"))
        XCTAssertEqual(r.existingAccount(email: "RENELT@example.com", excluding: "b")?.id, "a")
        XCTAssertNil(r.existingAccount(email: "renelt@example.com", excluding: "a"))
    }

    func testShortEmail() {
        XCTAssertEqual(Account(id: "a", email: "reneltlaurin.art@gmail.com").shortEmail, "reneltlaurin.art")
        XCTAssertNil(Account(id: "a").shortEmail)
        XCTAssertNil(Account(id: "a", email: "").shortEmail)
    }

    func testMakeIDSkipsTakenIDs() {
        var queue = ["AAAAAAAA-1111", "BBBBBBBB-2222"]
        let r = AccountRegistry().adding(Account(id: "aaaaaaaa"))
        XCTAssertEqual(r.makeID { queue.removeFirst() }, "bbbbbbbb")
    }

    func testCodableRoundtrip() throws {
        let r = AccountRegistry().adding(Account(id: "a")).updating("a", status: status, at: date)
        let back = try JSONDecoder().decode(AccountRegistry.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
    }
}

final class AccountFilesTests: XCTestCase {
    private var root: URL!
    private var files: AccountFiles!
    private let fm = FileManager.default

    override func setUp() {
        root = fm.temporaryDirectory.appendingPathComponent("hf-accounts-\(UUID().uuidString)", isDirectory: true)
        files = AccountFiles(configDir: root.appendingPathComponent("config", isDirectory: true),
                             supportDir: root.appendingPathComponent("support", isDirectory: true))
    }

    override func tearDown() {
        try? fm.removeItem(at: root)
    }

    private func touch(_ url: URL, _ text: String = "x") throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testPathsPerAccount() {
        XCTAssertEqual(files.cliHome(for: "a").path, root.appendingPathComponent("support/accounts/a").path)
        XCTAssertEqual(files.historyDir(for: "a").path, root.appendingPathComponent("config/accounts/a").path)
    }

    func testSaveAndLoadRoundtrip() {
        let r = AccountRegistry().adding(Account(id: "a", email: "x@y.z"))
        files.save(r)
        XCTAssertEqual(files.load(), r)
    }

    func testLoadMissingReturnsNil() {
        XCTAssertNil(files.load())
    }

    func testCorruptRegistryIsMovedAside() throws {
        try touch(files.registryURL, "not json")
        XCTAssertNil(files.load())
        XCTAssertFalse(fm.fileExists(atPath: files.registryURL.path))
        XCTAssertTrue(fm.fileExists(atPath: files.corruptRegistryURL.path))
    }

    func testRemoveDataDeletesBothFolders() throws {
        try touch(files.cliHome(for: "a").appendingPathComponent("f"))
        try touch(files.historyDir(for: "a").appendingPathComponent("f"))
        files.removeData(for: "a")
        XCTAssertFalse(fm.fileExists(atPath: files.cliHome(for: "a").path))
        XCTAssertFalse(fm.fileExists(atPath: files.historyDir(for: "a").path))
    }

    func testMigrationMovesLegacyHomeAndExistingHistory() {
        let moves = AccountBootstrap.migrationMoves(files: files, id: "a") {
            $0 == self.files.legacyCLIHome || $0 == self.files.legacyTransactions
        }
        XCTAssertEqual(moves, [
            FileMove(from: files.legacyCLIHome, to: files.cliHome(for: "a")),
            FileMove(from: files.legacyTransactions,
                     to: files.historyDir(for: "a").appendingPathComponent("transactions.json")),
        ])
    }

    func testNoMigrationWithoutLegacyHome() {
        XCTAssertTrue(AccountBootstrap.migrationMoves(files: files, id: "a") { _ in false }.isEmpty)
    }

    func testLoadOrMigrateCarriesLegacySessionOver() throws {
        try touch(files.legacyCLIHome.appendingPathComponent(".config/higgsfield/credentials.json"))
        try touch(files.legacyTransactions, "[]")

        let r = AccountBootstrap.loadOrMigrate(files: files) { _ in "first" }

        XCTAssertEqual(r.accounts.map(\.id), ["first"])
        XCTAssertEqual(r.activeID, "first")
        XCTAssertTrue(fm.fileExists(atPath: files.cliHome(for: "first")
            .appendingPathComponent(".config/higgsfield/credentials.json").path))
        XCTAssertTrue(fm.fileExists(atPath: files.historyDir(for: "first")
            .appendingPathComponent("transactions.json").path))
        XCTAssertFalse(fm.fileExists(atPath: files.legacyCLIHome.path))
        XCTAssertEqual(files.load(), r)
    }

    func testLoadOrMigratePrefersSavedRegistry() throws {
        let saved = AccountRegistry().adding(Account(id: "saved"))
        files.save(saved)
        try touch(files.legacyCLIHome.appendingPathComponent("f"))
        XCTAssertEqual(AccountBootstrap.loadOrMigrate(files: files) { _ in "new" }, saved)
        XCTAssertTrue(fm.fileExists(atPath: files.legacyCLIHome.path))
    }

    func testLoadOrMigrateAdoptsAccountFoldersWithoutRegistry() throws {
        try touch(files.cliHome(for: "zzz").appendingPathComponent("f"))
        try touch(files.accountsRoot.appendingPathComponent(".DS_Store"))
        let r = AccountBootstrap.loadOrMigrate(files: files) { _ in "new" }
        XCTAssertEqual(r.accounts.map(\.id), ["zzz"])
        XCTAssertEqual(r.activeID, "zzz")
    }

    func testLoadOrMigrateEmptyWhenNothingExists() {
        XCTAssertEqual(AccountBootstrap.loadOrMigrate(files: files) { _ in "new" }, AccountRegistry())
    }

    func testFailedHomeMoveLeavesLegacyForNextLaunch() throws {
        try touch(files.legacyCLIHome.appendingPathComponent("f"))
        // An occupied destination makes the move fail.
        try touch(files.cliHome(for: "first").appendingPathComponent("occupied"))

        XCTAssertEqual(AccountBootstrap.loadOrMigrate(files: files) { _ in "first" }, AccountRegistry())
        XCTAssertNil(files.load())
        XCTAssertTrue(fm.fileExists(atPath: files.legacyCLIHome.appendingPathComponent("f").path))
    }

    func testUnfinishedSignInsAreDropped() throws {
        let registry = AccountRegistry()
            .adding(Account(id: "done", email: "a@b.c"))
            .adding(Account(id: "pending"))
            .adding(Account(id: "migrated"), activate: false)
        try touch(files.historyDir(for: "pending").appendingPathComponent("f"))

        let kept = AccountBootstrap.droppingUnfinished(registry, files: files) { $0 == "migrated" }

        XCTAssertEqual(kept.accounts.map(\.id), ["done", "migrated"])
        XCTAssertEqual(kept.activeID, "done")
        XCTAssertFalse(fm.fileExists(atPath: files.historyDir(for: "pending").path))
    }
}
