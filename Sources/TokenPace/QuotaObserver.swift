import Foundation
import WidgetKit

final class QuotaObserver: ObservableObject {
    private var timer: Timer?
    private var coordinators: [QuotaSource: QuotaRefreshCoordinator] = [:]
    private var remoteHost: String?

    init() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)Extension/Data/Documents")
        let config = RemoteAccountConfiguration.load()
        // A missing or damaged pin file must never silently enable unpinned reads.
        let defaults = UserDefaults.standard
        if config?.pinned == true { defaults.set(true, forKey: "requireAccountPins") }
        let blocked = defaults.bool(forKey: "requireAccountPins") && config?.pinned != true
        let marker = directory.appendingPathComponent("remote-enabled")
        let previousHost = try? String(contentsOf: marker, encoding: .utf8)
        if !blocked && previousHost != config?.host {
            QuotaRefreshFiles(directory: directory, source: .remote).clear()
        }
        if let config {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? Data(config.host.utf8).write(to: marker, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
        } else if !blocked {
            try? FileManager.default.removeItem(at: marker)
        }
        remoteHost = blocked ? previousHost : config?.host
        for source in QuotaSource.allCases {
            coordinators[source] = QuotaRefreshCoordinator(
                files: QuotaRefreshFiles(directory: directory, source: source),
                fetch: { completion in
                    DispatchQueue.global(qos: .utility).async {
                        if blocked {
                            DispatchQueue.main.async { completion(.failure(.init(.accountUnverified))) }
                            return
                        }
                        let result: QuotaFetchResult
                        if source == .remote {
                            result = config.map { QuotaFetcher.fetchRemote($0) } ?? .failure(.init(.unavailable))
                        } else {
                            result = QuotaFetcher.fetchQuota()
                        }
                        let identified = result.flatMap { data -> QuotaFetchResult in
                            if let config, !config.accepts(data.accountEmail, source: source) { return .failure(.init(.accountUnverified)) }
                            return .success(data)
                        }
                        DispatchQueue.main.async { completion(identified) }
                    }
                },
                didChange: { WidgetCenter.shared.reloadAllTimelines() }
            )
        }
        // This timer only checks local files. Starting or waking the app sends no request.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.coordinators[.local]?.consumeRequest()
            self.coordinators[.remote]?.consumeRequest(remoteHost: self.remoteHost)
        }
    }

    deinit { timer?.invalidate() }
}
