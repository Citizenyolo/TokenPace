import Foundation

@main
struct QuotaRegression {
    static var checks = 0
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() { fatalError(message) }
    }

    static func payload(at date: Date, onlyGroup: String? = nil) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let groups: [[String: Any]] = [
            ["name": "Gemini Models", "buckets": [
                ["id": "gemini-weekly", "remaining_fraction": 0.42, "reset_time": formatter.string(from: date.addingTimeInterval(604800))],
                ["id": "gemini-5h", "remaining_fraction": 0.31, "reset_time": formatter.string(from: date.addingTimeInterval(18000))]]],
            ["name": "Claude and GPT models", "buckets": [
                ["id": "3p-weekly", "remaining_fraction": 0.24, "reset_time": formatter.string(from: date.addingTimeInterval(604800))],
                ["id": "3p-5h", "remaining_fraction": 0.13, "reset_time": formatter.string(from: date.addingTimeInterval(18000))]]]
        ]
        let reported = groups.filter { onlyGroup == nil || $0["name"] as? String == onlyGroup }
        return try! JSONSerialization.data(withJSONObject: ["status": "SUCCESS", "command": ["name": "usage", "data": ["groups": reported]]])
    }

    static func editBucket(_ bytes: Data, id: String, edit: (inout [String: Any]) -> Void) throws -> Data {
        var envelope = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        var command = envelope["command"] as! [String: Any]
        var data = command["data"] as! [String: Any]
        var groups = data["groups"] as! [[String: Any]]
        for i in groups.indices {
            var buckets = groups[i]["buckets"] as! [[String: Any]]
            for j in buckets.indices where buckets[j]["id"] as? String == id { edit(&buckets[j]) }
            groups[i]["buckets"] = buckets
        }
        data["groups"] = groups; command["data"] = data; envelope["command"] = command
        return try JSONSerialization.data(withJSONObject: envelope)
    }

    static func disabledQuotaChecks(at date: Date) throws {
        // Real CLI 1.4.3 response that stopped the installed widget on 2026-10-20.
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/weekly-exhausted.json")
        let observedAt = ISO8601DateFormatter().date(from: "2026-10-20T18:05:12Z")!
        let observed = QuotaFetcher.parse(try Data(contentsOf: fixture), fetchedAt: observedAt)
        expect(observed?.isFresh(at: observedAt) == true, "real exhausted-weekly response is fresh")
        expect(observed?.claude5hDisabled == true && observed?.claudeWeeklyRemaining == 0,
               "real response retains exhausted weekly and disabled five-hour states")
        expect(observed?.claude5hResetTime == "", "no invented five-hour reset")
        expect(observed?.gemini5hRemaining == 0.8889215588569641, "healthy group retains actual live value")

        // Quota-only capture from the 2026-10-21 incident: disabled fraction reset to one.
        let resetFixture = fixture.deletingLastPathComponent().appendingPathComponent("weekly-exhausted-reset.json")
        let resetAt = ISO8601DateFormatter().date(from: "2026-10-21T07:18:21Z")!
        let resetObserved = QuotaFetcher.parse(try Data(contentsOf: resetFixture), fetchedAt: resetAt)
        expect(resetObserved?.isFresh(at: resetAt) == true, "real disabled 100 percent response is fresh")
        expect(resetObserved?.claude5hRemaining == 1 && resetObserved?.claude5hDisabled == true,
               "disabled fraction remains faithful to upstream without enabling the quota")
        expect(resetObserved?.geminiWeeklyRemaining == 0.7676821351051331,
               "healthy quota survives the disabled five-hour reset")

        for prefix in ["gemini", "3p"] {
            let original = payload(at: date)
            let weeklyZero = try editBucket(original, id: "\(prefix)-weekly") { $0["remaining_fraction"] = 0.0 }
            let exhausted = try editBucket(weeklyZero, id: "\(prefix)-5h") {
                $0["remaining_fraction"] = 0.0; $0["disabled"] = true; $0.removeValue(forKey: "reset_time")
            }
            let parsed = QuotaFetcher.parse(exhausted, fetchedAt: date)!
            expect(parsed.isFresh(at: date), "either group may disable its five-hour bucket")
            expect(parsed.resetTimes.count == 3, "disabled bucket cannot schedule a fictitious reset")
            expect(parsed.isFresh(at: date.addingTimeInterval(299)), "disabled bucket does not immediately expire snapshot")
            expect(parsed.isFresh(at: date.addingTimeInterval(300)), "manual snapshot does not age stale after five minutes")
            let roundtrip = try JSONDecoder().decode(QuotaData.self, from: JSONEncoder().encode(parsed))
            expect(roundtrip == parsed && roundtrip.isFresh(at: date), "disabled state survives cache roundtrip")
            let disabledWithExpiredReset = try editBucket(exhausted, id: "\(prefix)-5h") {
                $0["reset_time"] = "2001-01-01T00:00:00Z"
            }
            expect(QuotaFetcher.parse(disabledWithExpiredReset, fetchedAt: date)?.isFresh(at: date) == true,
                   "irrelevant disabled reset is ignored")
            let missingActiveReset = try editBucket(exhausted, id: "\(prefix)-5h") { $0["disabled"] = false }
            expect(QuotaFetcher.parse(missingActiveReset, fetchedAt: date) == nil,
                   "active bucket still requires reset")
            for fraction in [0.1, 1.0] {
                let nonzeroDisabled = try editBucket(exhausted, id: "\(prefix)-5h") { $0["remaining_fraction"] = fraction }
                let nonzeroParsed = QuotaFetcher.parse(nonzeroDisabled, fetchedAt: date)!
                let storedFraction = prefix == "gemini" ? nonzeroParsed.gemini5hRemaining : nonzeroParsed.claude5hRemaining
                expect(storedFraction == fraction && nonzeroParsed.isFresh(at: date),
                       "disabled bucket accepts and preserves finite nonzero fraction")
                let cached = try JSONDecoder().decode(QuotaData.self, from: JSONEncoder().encode(nonzeroParsed))
                expect(cached == nonzeroParsed && cached.isFresh(at: date), "nonzero disabled cache stays valid")
                expect(cached.resetTimes.count == 3 && cached.isFresh(at: date.addingTimeInterval(299))
                       && cached.isFresh(at: date.addingTimeInterval(300)),
                       "nonzero disabled snapshot keeps active deadlines and excludes irrelevant reset")
                let inconsistent = try editBucket(nonzeroDisabled, id: "\(prefix)-weekly") { $0["remaining_fraction"] = 0.1 }
                expect(QuotaFetcher.parse(inconsistent, fetchedAt: date) == nil,
                       "nonzero disabled fraction still requires exhausted weekly")
            }
            for badFraction: Any in [-0.1, 1.1, "NaN", NSNull()] {
                let badDisabled = try editBucket(exhausted, id: "\(prefix)-5h") { $0["remaining_fraction"] = badFraction }
                expect(QuotaFetcher.parse(badDisabled, fetchedAt: date) == nil, "malformed disabled fraction rejected")
            }
            let missingFraction = try editBucket(exhausted, id: "\(prefix)-5h") { $0.removeValue(forKey: "remaining_fraction") }
            expect(QuotaFetcher.parse(missingFraction, fetchedAt: date) == nil, "missing disabled fraction rejected")
            for badFraction in [-0.1, 1.1, Double.nan, Double.infinity] {
                var badCache = parsed
                if prefix == "gemini" { badCache.gemini5hRemaining = badFraction }
                else { badCache.claude5hRemaining = badFraction }
                expect(!badCache.isValid(at: date), "cache cannot bypass disabled fraction validation")
            }
            let nonzeroWeekly = try editBucket(exhausted, id: "\(prefix)-weekly") { $0["remaining_fraction"] = 0.1 }
            expect(QuotaFetcher.parse(nonzeroWeekly, fetchedAt: date) == nil,
                   "disabled state requires exhausted weekly bucket")
            let disabledWeekly = try editBucket(exhausted, id: "\(prefix)-weekly") { $0["disabled"] = true }
            expect(QuotaFetcher.parse(disabledWeekly, fetchedAt: date) == nil, "weekly bucket cannot be disabled")
            let activeZero = try editBucket(weeklyZero, id: "\(prefix)-5h") { $0["remaining_fraction"] = 0.0 }
            expect(QuotaFetcher.parse(activeZero, fetchedAt: date)?.isFresh(at: date) == true,
                   "active zero percent with valid reset remains valid")
            let badWeeklyReset = try editBucket(exhausted, id: "\(prefix)-weekly") { $0.removeValue(forKey: "reset_time") }
            expect(QuotaFetcher.parse(badWeeklyReset, fetchedAt: date) == nil, "weekly reset remains mandatory")

        }
        let normal = QuotaFetcher.parse(payload(at: date), fetchedAt: date)!
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(normal)) as! [String: Any]
        legacy.removeValue(forKey: "gemini5hDisabled"); legacy.removeValue(forKey: "claude5hDisabled")
        let decoded = try JSONDecoder().decode(QuotaData.self, from: JSONSerialization.data(withJSONObject: legacy))
        expect(decoded.isFresh(at: date), "old installed caches without disabled fields still decode fresh")
    }

    static func noResetQuotaChecks(at date: Date) throws {
        let epoch = "1970-01-01T00:00:00Z"
        let original = payload(at: date)
        let weekly = try editBucket(original, id: "3p-weekly") {
            $0["remaining_fraction"] = 1.0
            $0["reset_time"] = epoch
        }
        let response = try editBucket(weekly, id: "3p-5h") {
            $0["remaining_fraction"] = 1.0
            $0["reset_time"] = epoch
        }
        let parsed = QuotaFetcher.parse(response, fetchedAt: date)
        expect(parsed?.isFresh(at: date) == true, "Unix epoch with full quota must not freeze the snapshot")
        let data = parsed!
        expect(data.gemini5hRemaining == 0.31 && data.geminiWeeklyRemaining == 0.42,
               "Gemini quotas publish with their reported values")
        expect(data.claude5hRemaining == 1 && data.claudeWeeklyRemaining == 1,
               "full Claude/GPT quotas are preserved")
        expect(QuotaPolicy.resetDate(data.claude5hResetTime) == nil
               && QuotaPolicy.resetDate(data.claudeWeeklyResetTime) == nil,
               "epoch produces no reset countdown, pacing or refresh trigger")
        let cached = try JSONDecoder().decode(QuotaData.self, from: JSONEncoder().encode(data))
        expect(cached.isFresh(at: date.addingTimeInterval(299)), "no-reset state survives cache roundtrip")
        expect(cached.isFresh(at: date.addingTimeInterval(300)), "no-reset snapshot has no synthetic expiry")

        for id in ["gemini-weekly", "gemini-5h", "3p-weekly", "3p-5h"] {
            let fullWithoutReset = try editBucket(original, id: id) {
                $0["remaining_fraction"] = 1.0; $0.removeValue(forKey: "reset_time")
            }
            let accepted = QuotaFetcher.parse(fullWithoutReset, fetchedAt: date)
            expect(accepted?.isFresh(at: date) == true, "full bucket without a reset is accepted: \(id)")
            let partialWithoutReset = try editBucket(fullWithoutReset, id: id) { $0["remaining_fraction"] = 0.9999 }
            expect(QuotaFetcher.parse(partialWithoutReset, fetchedAt: date) == nil,
                   "partially used bucket without a reset is rejected: \(id)")
        }
        let noWeekly = try editBucket(response, id: "3p-weekly") { $0.removeValue(forKey: "reset_time") }
        let noClaudeResets = try editBucket(noWeekly, id: "3p-5h") { $0.removeValue(forKey: "reset_time") }
        let observed = QuotaFetcher.parse(noClaudeResets, fetchedAt: date)
        expect(observed?.gemini?.weeklyRemaining == 0.42 && observed?.claude?.weeklyReset == epoch
               && observed?.claude?.fiveHourReset == epoch, "missing Claude reset fields preserve both groups")

        let partial = try editBucket(response, id: "3p-5h") { $0["remaining_fraction"] = 0.25 }
        expect(QuotaFetcher.parse(partial, fetchedAt: date) == nil, "partial quota requires a real reset")
        let expired = try editBucket(response, id: "3p-5h") {
            $0["reset_time"] = ISO8601DateFormatter().string(from: date.addingTimeInterval(-1))
        }
        expect(QuotaFetcher.parse(expired, fetchedAt: date) == nil, "an ordinary expired reset is still rejected")
    }

    static func partialQuotaChecks(at date: Date) throws {
        let geminiOnly = payload(at: date, onlyGroup: "Gemini Models")
        let gemini = QuotaFetcher.parse(geminiOnly, fetchedAt: date)!
        expect(gemini.gemini?.weeklyRemaining == 0.42 && gemini.gemini?.fiveHourRemaining == 0.31,
               "Gemini-only response preserves live fractions")
        expect(gemini.claude == nil && gemini.isFresh(at: date), "missing Claude/GPT does not make Gemini stale")
        let claude = QuotaFetcher.parse(payload(at: date, onlyGroup: "Claude and GPT models"), fetchedAt: date)!
        expect(claude.gemini == nil && claude.claude?.weeklyRemaining == 0.24 && claude.isFresh(at: date),
               "either complete group can stand alone")
        expect(QuotaFetcher.parse(payload(at: date, onlyGroup: "Unknown"), fetchedAt: date) == nil,
               "a response with no recognized quota is unavailable")
        let malformed = try editBucket(geminiOnly, id: "gemini-5h") { $0.removeValue(forKey: "reset_time") }
        expect(QuotaFetcher.parse(malformed, fetchedAt: date) == nil, "the only reported group still needs valid buckets")

        let clock = date
        let formatter = ISO8601DateFormatter()
        let expiry = clock.addingTimeInterval(10)
        let shortReset = try editBucket(payload(at: clock), id: "3p-5h") {
            $0["reset_time"] = formatter.string(from: expiry)
        }
        let both = QuotaFetcher.parse(shortReset, fetchedAt: clock)!
        expect(both.isFresh(both.gemini!, at: expiry) && !both.isFresh(both.claude!, at: expiry),
               "the other group's reset does not mark displayed Gemini quota stale")
    }

    static func manualRefreshChecks(at date: Date, directory: URL, original: QuotaData) throws {
        let local = QuotaRefreshFiles(directory: directory, source: .local)
        let remote = QuotaRefreshFiles(directory: directory, source: .remote)
        let host = "user@pi5"
        var clock = date
        var localCalls: [(QuotaFetchResult) -> Void] = []
        var remoteCalls: [(QuotaFetchResult) -> Void] = []
        func newLocal() -> QuotaRefreshCoordinator {
            QuotaRefreshCoordinator(files: local, now: { clock }, fetch: { localCalls.append($0) }, didChange: {})
        }
        var coordinator = newLocal()
        let other = QuotaRefreshCoordinator(files: remote, now: { clock }, fetch: { remoteCalls.append($0) }, didChange: {})

        func pump(_ ticks: Int = 1) {
            for _ in 0..<ticks {
                coordinator.consumeRequest()
                other.consumeRequest(remoteHost: host)
            }
        }
        func tap(_ files: QuotaRefreshFiles, remoteHost: String? = nil, at when: Date? = nil) throws {
            try files.enqueue(QuotaRefreshRequest(requestedAt: when ?? clock, remoteHost: remoteHost))
            pump()
        }
        func state() -> QuotaRefreshState? { local.state.readJSON(QuotaRefreshState.self) }
        try local.quota.write(original)
        pump(200)
        expect(localCalls.isEmpty && remoteCalls.isEmpty, "startup and repeated local queue inspection launch nothing")
        try tap(remote, remoteHost: "other@pi5")
        try tap(local, at: clock.addingTimeInterval(-11))
        try tap(local, at: clock.addingTimeInterval(11))
        expect(localCalls.isEmpty && remoteCalls.isEmpty, "wrong target and stale or future taps cannot launch")

        try Data("unreadable state".utf8).write(to: local.state.fileURL)
        try tap(local)
        expect(localCalls.isEmpty, "corrupt refresh state fails closed")
        try FileManager.default.removeItem(at: local.state.fileURL)

        try local.requestRefresh(at: clock, remoteHost: nil)
        pump()
        try tap(local)
        expect(localCalls.count == 1 && remoteCalls.isEmpty, "double tap starts one fetch for the selected source")
        let validation = QuotaFetcher.classifyFailure(
            stdout: #"{"error":{"code":403,"status":"PERMISSION_DENIED","reason":"VALIDATION_REQUIRED"}}"#,
            stderr: "", now: clock)
        expect(validation.issue == .verificationRequired, "specific verification takes precedence over 403")
        localCalls.removeFirst()(.failure(validation))
        expect(state()?.failure?.issue == .verificationRequired && local.quota.read() == original,
               "verification state persists without replacing prior values")
        coordinator = newLocal()
        for _ in 0..<240 {
            clock = clock.addingTimeInterval(30)
            pump(4)
        }
        expect(localCalls.isEmpty && remoteCalls.isEmpty && state()?.failure?.issue == .verificationRequired,
               "restart and hours of queue checks cannot retry a paused source")

        try tap(remote, remoteHost: host)
        expect(remoteCalls.count == 1 && localCalls.isEmpty, "local pause does not redirect or block remote manual refresh")
        let remoteQuota = QuotaFetcher.parse(payload(at: clock), fetchedAt: clock)!
        remoteCalls.removeFirst()(.success(remoteQuota))
        expect(remote.quota.read() == remoteQuota && local.quota.read() == original, "sources store their quota independently")

        try tap(local)
        localCalls.removeFirst()(.failure(.init(.unavailable)))
        expect(state()?.failure?.issue == .verificationRequired, "transient manual error preserves the known account pause")
        clock = clock.addingTimeInterval(10)
        try tap(local)
        let denied = QuotaFetcher.classifyFailure(stdout: "", stderr: "HTTP/2 403 Forbidden", now: clock)
        expect(denied.issue == .accessDenied, "generic 403 has a distinct state")
        localCalls.removeFirst()(.failure(denied))
        clock = clock.addingTimeInterval(10)
        try tap(local)
        let limited = QuotaFetcher.classifyFailure(stdout: "", stderr: "HTTP 429\nRetry-After: 120\n", now: clock)
        let retryAt = clock.addingTimeInterval(120)
        expect(limited.issue == .rateLimited && limited.retryAt == retryAt, "429 respects an explicit Retry-After")
        expect(QuotaFetcher.classifyFailure(stdout: "", stderr: "HTTP 429", now: clock).retryAt
               == clock.addingTimeInterval(1800), "429 without a deadline receives a local 30-minute cooldown")
        let rateDate = DateFormatter()
        rateDate.locale = Locale(identifier: "en_US_POSIX")
        rateDate.timeZone = TimeZone(secondsFromGMT: 0)
        rateDate.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        expect(QuotaFetcher.classifyFailure(stdout: "", stderr: "HTTP 429\nRetry-After: \(rateDate.string(from: retryAt))", now: clock).retryAt
               == retryAt, "HTTP-date Retry-After is supported")
        localCalls.removeFirst()(.failure(limited))
        clock = retryAt.addingTimeInterval(-1)
        coordinator = newLocal()
        try local.requestRefresh(at: clock, remoteHost: nil)
        expect(local.takeRequest() == nil, "widget request path does not queue a rate-limited tap")
        try tap(local)
        expect(localCalls.isEmpty, "restart and a manual tap cannot bypass rate limit")
        clock = retryAt
        pump(500)
        expect(localCalls.isEmpty, "expiry does not run a queued or automatic retry")
        try tap(local)
        let partial = QuotaFetcher.parse(payload(at: clock, onlyGroup: "Gemini Models"), fetchedAt: clock)!
        localCalls.removeFirst()(.success(partial))
        expect(local.quota.read() == partial && state()?.failure == nil,
               "one successful manual attempt clears the error and replaces absent quota groups")

        clock = clock.addingTimeInterval(60)
        try tap(local)
        let future = QuotaFetcher.parse(payload(at: clock.addingTimeInterval(1)), fetchedAt: clock.addingTimeInterval(1))!
        localCalls.removeFirst()(.success(future))
        pump(100)
        expect(localCalls.isEmpty && state()?.failure?.issue == .unavailable && local.quota.read() == partial,
               "invalid reply preserves the snapshot and cannot schedule retries")
    }

    static func main() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try disabledQuotaChecks(at: date)
        try noResetQuotaChecks(at: date)
        try partialQuotaChecks(at: date)
        let bytes = payload(at: date)
        let data = QuotaFetcher.parse(bytes, fetchedAt: date)!
        expect(data.gemini5hRemaining == 0.31 && data.claude5hRemaining == 0.13, "actual fractions preserved")
        expect(data.fetchedAt == date, "fetch time stamped")
        expect(data.isFresh(at: date.addingTimeInterval(299.999)), "fresh before boundary")
        expect(data.isFresh(at: date.addingTimeInterval(300)), "five minutes does not stale the manual snapshot")
        expect(!data.isFresh(at: date.addingTimeInterval(-1)), "future timestamp rejected")
        var invalid = data
        invalid.fetchedAt = nil
        expect(!invalid.isFresh(at: date), "legacy cache cannot claim freshness")
        let legacy = try JSONDecoder().decode(QuotaData.self, from: JSONEncoder().encode(invalid))
        expect(legacy.fetchedAt == nil, "legacy decode supported")
        for fraction in [-0.1, 1.1, Double.infinity, Double.nan] {
            invalid = data; invalid.gemini5hRemaining = fraction
            expect(!invalid.isFresh(at: date), "invalid fraction rejected")
        }
        for reset in ["", "garbage", "2027-01-15T08:00:00Z"] {
            invalid = data; invalid.gemini5hResetTime = reset
            expect(!invalid.isFresh(at: date), "invalid reset rejected")
        }
        invalid = data
        invalid.gemini5hResetTime = ISO8601DateFormatter().string(from: date.addingTimeInterval(10))
        expect(invalid.isFresh(at: date), "short reset accepted")
        expect(!invalid.isFresh(at: date.addingTimeInterval(10)), "expired reset suppresses pacing")
        let retry = date.addingTimeInterval(307)
        expect(QuotaPolicy.timelineDates(for: data, transitions: [retry], now: date).contains(retry), "exact manual cooldown transition scheduled")
        expect(QuotaPolicy.timelineDates(for: invalid, now: date).contains(date.addingTimeInterval(10)), "exact reset transition scheduled")
        expect(QuotaPolicy.resetDate("2027-01-15T08:00:00.123Z") != nil, "fractional ISO reset")
        expect(QuotaPolicy.resetDate("2027-01-15T08:00:00Z") != nil, "whole second ISO reset")
        expect(QuotaFetcher.parse(Data("{}".utf8), fetchedAt: date) == nil, "malformed payload")
        let text = String(data: bytes, encoding: .utf8)!
        expect(QuotaFetcher.parse(Data(text.replacingOccurrences(of: "SUCCESS", with: "ERROR").utf8), fetchedAt: date) == nil, "error envelope cannot publish otherwise-valid quota")
        expect(QuotaFetcher.parse(Data(text.replacingOccurrences(of: "\"usage\"", with: "\"other\"").utf8), fetchedAt: date) == nil, "wrong command cannot publish quota")
        var envelope = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        envelope.removeValue(forKey: "status")
        expect(QuotaFetcher.parse(try! JSONSerialization.data(withJSONObject: envelope), fetchedAt: date) == nil, "missing status cannot claim success")
        for replacement in ["null", "-0.1", "1.1", "\"bad\""] {
            expect(QuotaFetcher.parse(Data(text.replacingOccurrences(of: "0.31", with: replacement).utf8), fetchedAt: date) == nil, "invalid bucket cannot publish")
        }
        expect(QuotaFetcher.parse(Data(text.replacingOccurrences(of: "gemini-5h", with: "unknown").utf8), fetchedAt: date) == nil, "missing required bucket")
        expect(QuotaFetcher.parse(Data(text.replacingOccurrences(of: "gemini-5h", with: "gemini-weekly").utf8), fetchedAt: date) == nil, "duplicate required bucket")
        expect(QuotaFetcher.parse(Data(text.replacingOccurrences(of: "Gemini Models", with: "Unknown").utf8), fetchedAt: date) == nil, "wrong group")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = QuotaStore(fileURL: directory.appendingPathComponent("widget/Documents/quota.json"))
        expect(store.read() == nil, "missing file unavailable")
        try store.write(data)
        expect(store.read() == data, "production atomic store roundtrip")
        try Data("broken".utf8).write(to: store.fileURL)
        expect(store.read() == nil, "malformed cache unavailable")
        try store.write(data)

        try manualRefreshChecks(at: date, directory: directory, original: data)
        // Use a fake executable only; never invoke the installed CLI or live services.
        let executable = directory.appendingPathComponent("fake-agy")
        func script(_ contents: String) throws {
            try ("#!/bin/sh\n" + contents).write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }
        let liveFixture = String(data: payload(at: Date()), encoding: .utf8)!
        try script("cat <<'JSON'\n" + liveFixture + "\nJSON\n")
        let withoutIdentity = (try? QuotaFetcher.fetchQuota(executable: executable).get())
        expect(withoutIdentity?.gemini5hRemaining == 0.31, "production process success")
        expect(withoutIdentity?.accountEmail == nil, "missing identity leaves quota available")

        func fetchWithDiagnostics(_ lines: String) throws -> QuotaData? {
            try script("""
                [ "$1" = --log-file ] && [ "$2" = /dev/stderr ] || exit 1
                cat <<'DIAGNOSTICS' >&2
                \(lines)
                DIAGNOSTICS
                cat <<'JSON'
                \(liveFixture)
                JSON
                """)
            return (try? QuotaFetcher.fetchQuota(executable: executable).get())
        }
        let firstEmail = "first.account+work@example.com"
        let secondEmail = "second@example.net"
        let authPrefix = "I1202 09:00:46.752206       1 server_oauth.go:226] OAuth: authenticated successfully as "
        let pins = RemoteAccountConfiguration(host: "user@pi5", localEmail: firstEmail, remoteEmail: secondEmail)
        expect(pins.pinned && pins.accepts(firstEmail.uppercased(), source: .local), "local pin ignores case")
        expect(pins.accepts(secondEmail, source: .remote), "remote pin")
        expect(!pins.accepts(secondEmail, source: .local) && !pins.accepts(firstEmail, source: .remote), "reject swapped pins")
        expect(!pins.accepts(nil, source: .local), "fail closed on absent identity")
        expect(!RemoteAccountConfiguration(host: "a@b", localEmail: firstEmail, remoteEmail: firstEmail).pinned, "reject same identity")
        expect(!RemoteAccountConfiguration(host: "-x@b").valid, "reject SSH option")
        // Exercise the real remote filter with a disposable HOME and a fixture executable.
        let fakeBin = directory.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        let fakeCLI = fakeBin.appendingPathComponent("agy")
        func remote(_ lines: String, _ body: String, status: Int32 = 0) throws -> QuotaFetchResult {
            let code = """
            #!/bin/sh
            cat <<'ERR' >&2
            \(lines)
            https://example.invalid/oauth?code=PRIVATE_CANARY
            ERR
            cat <<'JSON'
            \(body)
            JSON
            exit \(status)
            """
            try code.write(to: fakeCLI, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeCLI.path)
            let task = Process(), pipe = Pipe()
            task.executableURL = URL(fileURLWithPath: "/bin/bash")
            task.environment = ["HOME": directory.path, "PATH": "/usr/bin:/bin", "TMPDIR": directory.path]
            let filter = QuotaFetcher.remoteScript(expected: secondEmail)
                .replacingOccurrences(of: "timeout -k 2 25 /usr/bin/python3", with: "/usr/bin/python3")
            task.arguments = ["-c", filter]
            task.standardOutput = pipe
            task.standardError = pipe
            try task.run()
            let reply = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let text = String(decoding: reply, as: UTF8.self)
            expect(task.terminationStatus == 0 && !text.contains("PRIVATE_CANARY") &&
                   !text.contains("OAuth") && !text.contains(firstEmail), "no raw diagnostics or foreign identity")
            return QuotaFetcher.decodeRemote(reply, now: date)
        }
        let noisy = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\"status\":", with: "\"metadata\":\"PRIVATE_CANARY\",\"status\":")
        let safe = try remote(authPrefix + secondEmail, noisy).get()
        expect(safe.accountEmail == secondEmail && safe.gemini5hRemaining == 0.31, "filtered quota roundtrip")
        for log in ["", authPrefix + firstEmail, authPrefix + firstEmail + "\n" + authPrefix + secondEmail] {
            guard case .failure(let issue) = try remote(log, noisy) else { fatalError("accepted wrong identity") }
            expect(issue.issue == .accountUnverified, "remote pin enforced before SSH return")
        }
        for (error, kind) in [("HTTP 429\nRetry-After: 80", QuotaRefreshIssue.rateLimited),
                              ("403 VALIDATION_REQUIRED", .verificationRequired), ("TOS_VIOLATION", .accessDenied),
                              ("Authentication required", .signInRequired), ("garbage", .unavailable)] {
            guard case .failure(let issue) = try remote(error, "PRIVATE_CANARY", status: 1) else { fatalError("lost error") }
            expect(issue.issue == kind, "remote error normalization")
            if kind == .rateLimited { expect(issue.retryAt == date.addingTimeInterval(80), "remote backoff preserved") }
        }
        let first = try fetchWithDiagnostics(authPrefix + firstEmail)!
        let second = try fetchWithDiagnostics(authPrefix + secondEmail)!
        expect(first.accountEmail == firstEmail && second.accountEmail == secondEmail,
               "each fetch attaches the account reported by that invocation")
        let ambiguous = try fetchWithDiagnostics(authPrefix + firstEmail + "\n" + authPrefix + secondEmail)
        expect(ambiguous?.gemini != nil && ambiguous?.accountEmail == nil,
               "conflicting identity lines do not label a quota")
        let unrelated = try fetchWithDiagnostics("Authentication failed for \(firstEmail)")
        expect(unrelated?.gemini != nil && unrelated?.accountEmail == nil,
               "unrelated email in diagnostics does not label a quota")
        let pluginNotice = try fetchWithDiagnostics("I1202 09:00:46.752206       1 plugin.go:46] Authentication required by plugin")
        expect(pluginNotice?.gemini != nil,
               "an informational diagnostic does not cancel the reported quota")
        try store.write(first)
        expect(store.read()?.accountEmail == firstEmail, "the account is written with the quotas")
        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600,
               "the atomically replaced cache is readable only by the owner")
        try store.write(withoutIdentity!)
        expect(store.read()?.accountEmail == nil, "a new response without an account clears the old label")
        try script("cat <<'JSON'\n" + liveFixture + "\nJSON\nexit 1\n")
        expect((try? QuotaFetcher.fetchQuota(executable: executable).get()) == nil, "nonzero exit cannot fabricate fresh data")
        func fakeFailure(writing lines: String) throws -> QuotaRefreshFailure? {
            try script("cat <<'ERROR' >&2\n" + lines + "\nERROR\nexit 1\n")
            if case .failure(let failure) = QuotaFetcher.fetchQuota(executable: executable) {
                return failure
            }
            return nil
        }
        let blocked = try fakeFailure(writing: "HTTP 403 PERMISSION_DENIED: VALIDATION_REQUIRED")
        expect(blocked?.issue == .verificationRequired, "fake subprocess verification becomes a typed failure")
        let forbidden = try fakeFailure(writing: "HTTP/2 403 Forbidden")
        expect(forbidden?.issue == .accessDenied, "fake subprocess permission denial becomes a typed failure")
        let waitStart = Date()
        let throttled = try fakeFailure(writing: "HTTP 429\nRetry-After: 120")
        expect(throttled?.issue == .rateLimited &&
               (throttled?.retryAt?.timeIntervalSince(waitStart) ?? 0) >= 120,
               "fake subprocess rate limit carries Retry-After")
        try script("exec /bin/sleep 5\n")
        let start = Date()
        expect((try? QuotaFetcher.fetchQuota(executable: executable, timeout: 0.1).get()) == nil, "hung process timeout")
        expect(Date().timeIntervalSince(start) < 2, "timeout bounded")
        try script("/usr/bin/yes x | /usr/bin/head -c 1500000\n")
        expect((try? QuotaFetcher.fetchQuota(executable: executable, timeout: 2).get()) == nil, "oversized output bounded without pipe deadlock")

        try script("""
            /usr/bin/open -h 2>&1 | /usr/bin/grep -q 'Operation not permitted' || exit 1
            cat <<'JSON'
            \(liveFixture)
            JSON
            """)
        expect((try? QuotaFetcher.fetchQuota(executable: executable, timeout: 2).get())?.gemini5hRemaining == 0.31,
               "the background profile denies the system browser opener")
        try script("printf 'Authentication required.\\n' >&2\nexec /bin/sleep 5\n")
        let authStart = Date()
        if case .failure(let issue) = QuotaFetcher.fetchQuota(executable: executable, timeout: 3) {
            expect(issue.issue == .signInRequired, "a sign-in prompt produces a typed failure without publishing")
        } else {
            expect(false, "a sign-in prompt cannot publish")
        }
        expect(Date().timeIntervalSince(authStart) < 1.5, "a sign-in request cancels the CLI before timeout")

        try script("read line || exit 1\ncat <<'JSON'\n" + liveFixture + "\nJSON\n")

        let originalStdin = dup(STDIN_FILENO)
        let hangingPipe = Pipe()
        dup2(hangingPipe.fileHandleForReading.fileDescriptor, STDIN_FILENO)

        let stdinStart = Date()
        expect((try? QuotaFetcher.fetchQuota(executable: executable, timeout: 1).get()) == nil, "interactive prompt does not hang (fast fail on /dev/null)")
        expect(Date().timeIntervalSince(stdinStart) < 0.8, "interactive process fails quickly without waiting")

        dup2(originalStdin, STDIN_FILENO)
        close(originalStdin)
        // Keep the write end alive until after the fetch
        withExtendedLifetime(hangingPipe) {}

        expect(RemoteAccountConfiguration(host: "user@pi5").valid, "valid SSH destination")
        expect(!RemoteAccountConfiguration(host: "user@pi5;evil").valid, "reject shell metacharacters in SSH destination")
        var local = QuotaData(); local.accountEmail = "first@example.com"
        var remote = QuotaData(); remote.accountEmail = "second@example.com"
        let two = AccountViewState(local: local, remote: remote, remoteConfigured: true, preferRemote: true)
        expect(two.canSwitch && two.selected?.accountEmail == remote.accountEmail, "two accounts can switch to remote")
        let one = AccountViewState(local: local, remote: nil, remoteConfigured: true, preferRemote: true)
        expect(!one.canSwitch && one.canSelectSource && one.selectedSource == .remote, "an empty configured source can be selected for its first manual refresh")
        remote.accountEmail = "FIRST@example.com"
        let duplicate = AccountViewState(local: local, remote: remote, remoteConfigured: true, preferRemote: true)
        expect(!duplicate.canSwitch && duplicate.selected?.accountEmail == local.accountEmail, "same account on both hosts hides arrows")
        remote.accountEmail = "second@example.com"
        let onlyRemote = AccountViewState(local: nil, remote: remote, remoteConfigured: true, preferRemote: false)
        expect(!onlyRemote.canSwitch && onlyRemote.canSelectSource && onlyRemote.selectedSource == .local, "the local source can still receive its first manual refresh")
        let noRemote = AccountViewState(local: local, remote: remote, remoteConfigured: false, preferRemote: true)
        expect(!noRemote.canSwitch && noRemote.selected?.accountEmail == local.accountEmail, "unconfigured remote cache is ignored")
        expect(QuotaPolicy.isCleanWindow(remaining: 1, reset: QuotaPolicy.noResetTimestamp), "full quota with no reset is a clean window")
        expect(!QuotaPolicy.isCleanWindow(remaining: 0.9999, reset: QuotaPolicy.noResetTimestamp), "rounded full quota is not a clean window")
        expect(!QuotaPolicy.isCleanWindow(remaining: 1, reset: "2026-12-10T12:00:00Z"), "a concrete reset takes precedence over a clean window")
        print("Passed \(checks) production-code regression checks; no live CLI/network/widget access.")
    }
}
