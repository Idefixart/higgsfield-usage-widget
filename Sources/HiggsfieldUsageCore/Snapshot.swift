import Foundation

// Written by the main app after every fetch, read by the WidgetKit extension
// through the shared App Group container.

public let appGroupID = "group.com.higgsfield.usage-widget"

public struct CreditsSnapshot: Codable {
    public struct Model: Codable {
        public var name: String
        public var credits: Double
        public var generations: Int
        public init(name: String, credits: Double, generations: Int) {
            self.name = name
            self.credits = credits
            self.generations = generations
        }
    }

    public var credits: Double
    public var plan: String
    public var topModels: [Model]
    public var windowLabel: String
    public var warnBelow: Double
    public var updatedAt: Date
    public var error: String?
    // Added with the redesign. Optional, so a snapshot written by an older
    // build still decodes until the app writes the next one.
    public var todaySpent: Double?
    public var runwayDays: Double?
    public var ringFraction: Double?
    public var accountLabel: String?

    public init(credits: Double, plan: String, topModels: [Model], windowLabel: String,
                warnBelow: Double, updatedAt: Date, error: String?,
                todaySpent: Double? = nil, runwayDays: Double? = nil,
                ringFraction: Double? = nil, accountLabel: String? = nil) {
        self.credits = credits
        self.plan = plan
        self.topModels = topModels
        self.windowLabel = windowLabel
        self.warnBelow = warnBelow
        self.updatedAt = updatedAt
        self.error = error
        self.todaySpent = todaySpent
        self.runwayDays = runwayDays
        self.ringFraction = ringFraction
        self.accountLabel = accountLabel
    }

    public static let placeholder = CreditsSnapshot(
        credits: 2451, plan: "creator",
        topModels: [
            Model(name: "Seedance 2.5", credits: 486, generations: 12),
            Model(name: "Nano Banana Pro", credits: 240, generations: 120),
            Model(name: "Kling 3.0", credits: 180, generations: 9),
        ],
        windowLabel: "7D", warnBelow: 500, updatedAt: Date(), error: nil,
        todaySpent: 42, runwayDays: 18, ringFraction: 0.62, accountLabel: "studio")
}

public enum SharedStore {
    /// `containerURL(...)` works when the calling binary carries the app-group
    /// entitlement (the sandboxed widget); the non-sandboxed main app falls
    /// back to the literal path, which is the same folder.
    public static var containerURL: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(appGroupID)", isDirectory: true)
    }

    public static var snapshotURL: URL { containerURL.appendingPathComponent("credits-snapshot.json") }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func write(_ snapshot: CreditsSnapshot) {
        write(snapshot, to: snapshotURL)
    }

    public static func read() -> CreditsSnapshot? {
        read(from: snapshotURL)
    }

    /// URL-taking variants exist so the disk path is testable without writing
    /// into the real App Group container.
    static func write(_ snapshot: CreditsSnapshot, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func read(from url: URL) -> CreditsSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(CreditsSnapshot.self, from: data)
    }
}
