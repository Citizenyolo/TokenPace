import Foundation

enum QuotaSource: String, CaseIterable {
    case local, remote

    var snapshot: String { self == .remote ? "quota-remote.json" : "quota.json" }
}

enum QuotaRefreshIssue: String, Error, Codable {
    case verificationRequired, accessDenied, signInRequired, rateLimited
    case unavailable, accountUnverified
}

struct QuotaRefreshFailure: Error, Codable {
    let issue: QuotaRefreshIssue
    let retryAt: Date?

    init(_ issue: QuotaRefreshIssue, retryAt: Date? = nil) {
        self.issue = issue
        self.retryAt = retryAt
    }
}

typealias QuotaFetchResult = Result<QuotaData, QuotaRefreshFailure>

struct QuotaRefreshState: Codable {
    let attemptedAt: Date
    let inProgress: Bool
    let failure: QuotaRefreshFailure?

    var progressDeadline: Date { attemptedAt.addingTimeInterval(45) }
    func isRefreshing(at date: Date) -> Bool { inProgress && date < progressDeadline }

    func allowsRequest(at date: Date) -> Bool {
        guard !isRefreshing(at: date), date.timeIntervalSince(attemptedAt) >= 10 else { return false }
        return failure?.retryAt.map { $0 <= date } ?? true
    }
}

struct QuotaRefreshRequest: Codable {
    let requestedAt: Date
    let remoteHost: String?
}

struct QuotaRefreshFiles {
    let directory: URL
    let source: QuotaSource

    var state: QuotaStore { store("refresh-\(source.rawValue).json") }
    var quota: QuotaStore { store(source.snapshot) }
    private var request: QuotaStore { store("request-\(source.rawValue).json") }

    func stateForRequest() throws -> QuotaRefreshState {
        do {
            let bytes = try Data(contentsOf: state.fileURL)
            return try JSONDecoder().decode(QuotaRefreshState.self, from: bytes)
        } catch CocoaError.fileReadNoSuchFile {
            return QuotaRefreshState(attemptedAt: .distantPast, inProgress: false, failure: nil)
        }
    }

    func requestRefresh(at date: Date, remoteHost: String?) throws {
        guard source == .local || remoteHost != nil,
              try stateForRequest().allowsRequest(at: date) else { return }
        try enqueue(QuotaRefreshRequest(requestedAt: date, remoteHost: remoteHost))
    }

    func enqueue(_ value: QuotaRefreshRequest) throws {
        try request.writeJSON(value)
    }

    func takeRequest() -> QuotaRefreshRequest? {
        let consumed = directory.appendingPathComponent(".request-\(UUID().uuidString)")
        // Rename before reading so a simultaneous tap cannot replace the consumed request.
        guard (try? FileManager.default.moveItem(at: request.fileURL, to: consumed)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: consumed) }
        return QuotaStore(fileURL: consumed).readJSON(QuotaRefreshRequest.self)
    }

    func clear() {
        for file in [state, quota, request] {
            try? FileManager.default.removeItem(at: file.fileURL)
        }
    }

    private func store(_ name: String) -> QuotaStore {
        QuotaStore(fileURL: directory.appendingPathComponent(name))
    }
}
