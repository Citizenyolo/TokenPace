import Darwin
import Foundation

struct QuotaData: Codable, Equatable {
    // Preserve the cache keys used by earlier versions. An absent group has no values.
    var geminiWeeklyRemaining: Double? = nil
    var geminiWeeklyResetTime: String? = nil
    var gemini5hRemaining: Double? = nil
    var gemini5hResetTime: String? = nil
    var claudeWeeklyRemaining: Double? = nil
    var claudeWeeklyResetTime: String? = nil
    var claude5hRemaining: Double? = nil
    var claude5hResetTime: String? = nil

    var fetchedAt: Date? = nil
    var producerRevision: String? = nil
    var gemini5hDisabled: Bool? = nil
    var claude5hDisabled: Bool? = nil
    var accountEmail: String? = nil

    var gemini: QuotaGroup? {
        guard let geminiWeeklyRemaining, let geminiWeeklyResetTime,
              let gemini5hRemaining, let gemini5hResetTime else { return nil }
        return QuotaGroup(weeklyRemaining: geminiWeeklyRemaining, weeklyReset: geminiWeeklyResetTime,
                          fiveHourRemaining: gemini5hRemaining, fiveHourReset: gemini5hResetTime,
                          fiveHourDisabled: gemini5hDisabled == true)
    }

    var claude: QuotaGroup? {
        guard let claudeWeeklyRemaining, let claudeWeeklyResetTime,
              let claude5hRemaining, let claude5hResetTime else { return nil }
        return QuotaGroup(weeklyRemaining: claudeWeeklyRemaining, weeklyReset: claudeWeeklyResetTime,
                          fiveHourRemaining: claude5hRemaining, fiveHourReset: claude5hResetTime,
                          fiveHourDisabled: claude5hDisabled == true)
    }

    private var groups: [QuotaGroup] { [gemini, claude].compactMap { $0 } }

    var resetTimes: [String] { groups.flatMap(\.resetTimes) }

    func isValid(at date: Date) -> Bool {
        !groups.isEmpty && groups.allSatisfy { $0.isValid(at: date) }
    }

    func isFresh(at date: Date) -> Bool {
        !groups.isEmpty && groups.allSatisfy { isFresh($0, at: date) }
    }

    func isFresh(_ group: QuotaGroup, at date: Date) -> Bool {
        guard let fetchedAt, fetchedAt <= date,
              group.isValid(at: fetchedAt) else { return false }
        return group.resetTimes.allSatisfy { reset in
            reset == QuotaPolicy.noResetTimestamp || QuotaPolicy.resetDate(reset).map { $0 > date } == true
        }
    }
}

struct QuotaGroup {
    let weeklyRemaining: Double
    let weeklyReset: String
    let fiveHourRemaining: Double
    let fiveHourReset: String
    let fiveHourDisabled: Bool

    var resetTimes: [String] { fiveHourDisabled ? [weeklyReset] : [weeklyReset, fiveHourReset] }

    func isValid(at date: Date) -> Bool {
        guard (0...1).contains(fiveHourRemaining),
              validBucket(weeklyRemaining, reset: weeklyReset, duration: 7 * 24 * 3600, at: date) else { return false }
        // A disabled five-hour bucket can retain a fraction but has no active reset.
        if fiveHourDisabled { return weeklyRemaining == 0 }
        return validBucket(fiveHourRemaining, reset: fiveHourReset, duration: 5 * 3600, at: date)
    }

    private func validBucket(_ fraction: Double, reset: String, duration: TimeInterval, at date: Date) -> Bool {
        guard (0...1).contains(fraction) else { return false }
        // Full quota can use the Unix epoch in place of a deadline.
        if reset == QuotaPolicy.noResetTimestamp { return fraction == 1 }
        guard let end = QuotaPolicy.resetDate(reset) else { return false }
        return end > date && end.timeIntervalSince(date) <= duration + 60
    }
}

enum QuotaBuildIdentity {
    static var revision: String {
        Bundle.main.object(forInfoDictionaryKey: "TokenPaceSourceRevision") as? String ?? "unversioned"
    }
}

// A local successful read is not proof that the CLI contacted its upstream service.
enum QuotaPolicy {
    static let fetchTimeout: TimeInterval = 30
    static let noResetTimestamp = "1970-01-01T00:00:00Z"

    static func isCleanWindow(remaining: Double, reset: String) -> Bool {
        remaining == 1 && reset == noResetTimestamp
    }

    static func resetDate(_ value: String?) -> Date? {
        guard let value, value != noResetTimestamp else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    static func timelineDates(for data: QuotaData?, transitions extra: [Date] = [], now: Date) -> [Date] {
        let end = now.addingTimeInterval(120 * 60)
        var dates = (0..<120).map { now.addingTimeInterval(Double($0) * 60) }
        let resets = data?.resetTimes.compactMap { resetDate($0) } ?? []
        dates += (resets + extra).filter { $0 > now && $0 <= end }
        return Array(Set(dates)).sorted()
    }
}

struct QuotaStore {
    let fileURL: URL

    func read() -> QuotaData? { readJSON(QuotaData.self) }
    func write(_ data: QuotaData) throws { try writeJSON(data) }

    func readJSON<T: Decodable>(_ type: T.Type) -> T? {
        guard let bytes = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(type, from: bytes)
    }

    func writeJSON<T: Encodable>(_ data: T) throws {
        let files = FileManager.default
        let parent = fileURL.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(".quota-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }

        let temporary = staging.appendingPathComponent(fileURL.lastPathComponent)
        try JSONEncoder().encode(data).write(to: temporary)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        guard rename(temporary.path, fileURL.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

// Data models corresponding to `agy --output-format json -p "/usage"`
struct UsageResponse: Codable {
    let status: String?
    let command: UsageCommand
}

struct UsageCommand: Codable {
    let name: String?
    let data: UsageData
}

struct UsageData: Codable {
    let groups: [UsageGroup]
}

struct UsageGroup: Codable {
    let name: String
    let buckets: [UsageBucket]
}

struct UsageBucket: Codable {
    let id: String
    let remaining_fraction: Double?
    let reset_time: String?
    let disabled: Bool?
}

// Optional private configuration; absent or invalid means legacy single-account mode.
struct RemoteAccountConfiguration: Codable {
    let host: String
    var localEmail: String? = nil
    var remoteEmail: String? = nil

    var pinned: Bool {
        guard let localEmail, let remoteEmail else { return false }
        let pattern = #"^[^\s@]+@[^\s@]+[.][^\s@]+$"#
        return [localEmail, remoteEmail].allSatisfy {
            $0.range(of: pattern, options: .regularExpression) != nil
        } && localEmail.lowercased() != remoteEmail.lowercased()
    }

    func accepts(_ email: String?, source: QuotaSource) -> Bool {
        guard let email, !email.isEmpty else { return false }
        if localEmail == nil && remoteEmail == nil { return true }
        return pinned && email.lowercased() == (source == .local ? localEmail : remoteEmail)?.lowercased()
    }

    var valid: Bool {
        !host.hasPrefix("-") && host.range(of: #"^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil
    }

    static func load() -> Self? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TokenPace/accounts.json")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(Self.self, from: data), config.valid else { return nil }
        return config
    }
}

// The two controls are useful only when both snapshots identify distinct accounts.
struct AccountViewState {
    let local: QuotaData?
    let remote: QuotaData?
    let remoteConfigured: Bool
    let preferRemote: Bool

    var canSwitch: Bool {
        guard remoteConfigured, let first = local?.accountEmail, let second = remote?.accountEmail,
              !first.isEmpty, !second.isEmpty else { return false }
        return first.caseInsensitiveCompare(second) != .orderedSame
    }

    // A configured source must be reachable before its first manual snapshot.
    var canSelectSource: Bool {
        remoteConfigured && (local?.accountEmail == nil || remote?.accountEmail == nil || canSwitch)
    }

    var selectedSource: QuotaSource {
        canSelectSource && preferRemote ? .remote : .local
    }

    var selected: QuotaData? { selectedSource == .remote ? remote : local }
}
