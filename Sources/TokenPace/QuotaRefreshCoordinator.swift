import Foundation

// Called on the main queue. A fresh request written by the widget is the only fetch trigger.
final class QuotaRefreshCoordinator {
    private let files: QuotaRefreshFiles
    private let now: () -> Date
    private let fetch: (@escaping (QuotaFetchResult) -> Void) -> Void
    private let didChange: () -> Void
    private var inFlight = false

    init(files: QuotaRefreshFiles, now: @escaping () -> Date = Date.init,
         fetch: @escaping (@escaping (QuotaFetchResult) -> Void) -> Void,
         didChange: @escaping () -> Void) {
        self.files = files
        self.now = now
        self.fetch = fetch
        self.didChange = didChange
    }

    func consumeRequest(remoteHost: String? = nil) {
        guard let request = files.takeRequest(), !inFlight,
              request.remoteHost == remoteHost,
              files.source == .local || remoteHost != nil else { return }
        let date = now()
        let age = date.timeIntervalSince(request.requestedAt)
        guard (0..<10).contains(age),
              let state = try? files.stateForRequest(), state.allowsRequest(at: date) else { return }
        let previousFailure = state.failure
        let pending = QuotaRefreshState(attemptedAt: date, inProgress: true, failure: previousFailure)
        // Persist the attempt before contacting the service, including across relaunch.
        guard (try? files.state.writeJSON(pending)) != nil else { return }
        inFlight = true
        didChange()
        fetch { [weak self] result in
            guard let self else { return }
            self.inFlight = false
            let failure: QuotaRefreshFailure?
            switch result {
            case .success(let data):
                let fresh = data.isFresh(at: self.now())
                let published = fresh && (try? self.files.quota.write(data)) != nil
                failure = published ? nil : (previousFailure ?? QuotaRefreshFailure(.unavailable))
            case .failure(let issue):
                // An unrelated transient error cannot clear an existing account pause.
                failure = issue.issue == .unavailable ? (previousFailure ?? issue) : issue
            }
            try? self.files.state.writeJSON(QuotaRefreshState(attemptedAt: date, inProgress: false, failure: failure))
            self.didChange()
        }
    }
}
