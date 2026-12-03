import Foundation
import AppKit
import WidgetKit
import Network

class QuotaObserver: ObservableObject {
    private var cliWatcher: DispatchSourceFileSystemObject?
    private var ideWatcher: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var terminationObserver: NSObjectProtocol?
    private var networkMonitor: NWPathMonitor?
    private var monitorGeneration = 0
    private lazy var coordinator = QuotaRefreshCoordinator(networkAvailable: false, fetch: { completion in
        DispatchQueue.global(qos: .utility).async {
            let data = QuotaFetcher.fetchQuota()
            let config = RemoteAccountConfiguration.load()
            let verified = config == nil || data?.accountEmail != nil
            DispatchQueue.main.async { completion(verified ? data : nil) }
        }
    }, publish: { data in
        guard let bundleID = Bundle.main.bundleIdentifier else {
            throw CocoaError(.fileNoSuchFile)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let file = home.appendingPathComponent("Library/Containers/\(bundleID)Extension/Data/Documents/quota.json")
        try QuotaStore(fileURL: file).write(data)
        WidgetCenter.shared.reloadAllTimelines()
    })

    private lazy var remoteCoordinator = QuotaRefreshCoordinator(networkAvailable: false, fetch: { completion in
        DispatchQueue.global(qos: .utility).async {
            let data = RemoteAccountConfiguration.load().flatMap { QuotaFetcher.fetchRemote($0) }
            DispatchQueue.main.async { completion(data) }
        }
    }, publish: { data in
        guard let bundleID = Bundle.main.bundleIdentifier else { throw CocoaError(.fileNoSuchFile) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let file = home.appendingPathComponent("Library/Containers/\(bundleID)Extension/Data/Documents/quota-remote.json")
        try QuotaStore(fileURL: file).write(data)
        WidgetCenter.shared.reloadAllTimelines()
    })

    init() { start() }

    func start() {
        guard timer == nil else { return }
        prepareAccountCaches()
        coordinator.connectivityChanged(available: false)
        setupWatchers()
        monitorGeneration += 1
        let id = monitorGeneration
        let monitor = NWPathMonitor()
        networkMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            DispatchQueue.main.async {
                guard let self, self.monitorGeneration == id, self.networkMonitor != nil else { return }
                self.coordinator.connectivityChanged(available: available)
                self.remoteCoordinator.connectivityChanged(available: available)
            }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.coordinator.tick()
            if RemoteAccountConfiguration.load() != nil { self?.remoteCoordinator.tick() }
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.stop() }
        coordinator.start()
        if RemoteAccountConfiguration.load() != nil { remoteCoordinator.start() }
    }

    func stop() {
        coordinator.stop()
        remoteCoordinator.stop()
        monitorGeneration += 1
        networkMonitor?.cancel()
        networkMonitor = nil
        timer?.invalidate()
        timer = nil
        cliWatcher?.cancel()
        ideWatcher?.cancel()
        cliWatcher = nil
        ideWatcher = nil
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        terminationObserver = nil
    }

    deinit {
        networkMonitor?.cancel()
        timer?.invalidate()
        cliWatcher?.cancel()
        ideWatcher?.cancel()
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    private func prepareAccountCaches() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)Extension/Data/Documents")
        let files = FileManager.default
        try? files.createDirectory(at: directory, withIntermediateDirectories: true)
        let marker = directory.appendingPathComponent("remote-enabled")
        guard let config = RemoteAccountConfiguration.load() else {
            try? files.removeItem(at: marker)
            return
        }
        if (try? String(contentsOf: marker, encoding: .utf8)) != config.host {
            try? files.removeItem(at: directory.appendingPathComponent("quota-remote.json"))
        }
        // Never display an unlabelled snapshot in two-account mode.
        for name in ["quota.json", "quota-remote.json"] {
            let url = directory.appendingPathComponent(name)
            if QuotaStore(fileURL: url).read()?.accountEmail == nil { try? files.removeItem(at: url) }
        }
        try? Data(config.host.utf8).write(to: marker, options: .atomic)
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
    }

    private func setupWatchers() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cliURL = home.appendingPathComponent(".gemini/antigravity-cli/conversations")
        let ideURL = home.appendingPathComponent(".gemini/antigravity-ide/conversations")
        
        cliWatcher = createWatcher(for: cliURL)
        ideWatcher = createWatcher(for: ideURL)
    }
    
    private func createWatcher(for url: URL) -> DispatchSourceFileSystemObject? {
        let fd = open(url.path, O_EVTONLY)
        guard fd != -1 else { return nil }
        
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .global(qos: .background))
        
        watcher.setEventHandler { [weak self] in
            DispatchQueue.main.async {
                self?.coordinator.activity()
            }
        }
        
        watcher.setCancelHandler {
            close(fd)
        }
        
        watcher.resume()
        return watcher
    }
    
}
