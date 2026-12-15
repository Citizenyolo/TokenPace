import Foundation
import Darwin
import OSLog
import CryptoKit

struct QuotaFetcher {
    private static let logger = Logger(subsystem: "io.github.citizenyolo.TokenPace", category: "quota")
    private static let authenticatedAccount = try! NSRegularExpression(
        pattern: #"(?m)^I[0-9]{4} [0-9:.]+ +[0-9]+ server_oauth[.]go:[0-9]+\] OAuth: authenticated successfully as ([A-Za-z0-9.!#$%&'*+/=?^_{|}~-]+@[A-Za-z0-9-]+(?:[.][A-Za-z0-9-]+)+)[ \t]*\r?$"#
    )

    // Agy can start interactive OAuth in print mode after silent auth fails.
    // Block the macOS browser opener for the CLI and its descendants.
    private static let backgroundProfile = """
    (version 1)
    (allow default)
    (deny process-exec (literal "/usr/bin/open"))
    (deny mach-lookup (global-name "com.apple.coreservices.launchservicesd") (global-name "com.apple.lsd.open"))
    """

    private static func reject(_ reason: String) -> QuotaData? {
        logger.error("Quota refresh rejected: \(reason, privacy: .public)")
        return nil
    }

    static func fetchQuota() -> QuotaFetchResult {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return fetchQuota(executable: home.appendingPathComponent(".local/bin/agy"))
    }

    static func fetchQuota(executable: URL, timeout: TimeInterval = QuotaPolicy.fetchTimeout) -> QuotaFetchResult {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        task.arguments = ["-p", backgroundProfile, executable.path, "--log-file", "/dev/stderr",
                          "--output-format", "json", "-p", "/usage"]
        task.environment = ProcessInfo.processInfo.environment.merging(
            ["AGY_CLI_DISABLE_AUTO_UPDATE": "true", "BROWSER": "/bin/false"], uniquingKeysWith: { _, value in value }
        )
        return fetch(task: task, timeout: timeout)
    }

    static func remoteScript(expected: String?) -> String {
        let digest = expected.map {
            SHA256.hash(data: Data($0.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        } ?? ""
        // Isolate browser launchers on the Pi and bound the remote process lifetime.
        return ##"""
        set -eu
        d=$(mktemp -d "${TMPDIR:-/tmp}/tokenpace.XXXXXXXX") || exit 1
        trap 'rm -rf "$d"' EXIT
        printf '#!/bin/sh\nexit 1\n' > "$d/xdg-open"
        chmod 700 "$d/xdg-open"
        cp "$d/xdg-open" "$d/open"
        unset DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS
        export PATH="$d:$PATH" BROWSER=/bin/false CI=true AGY_CLI_DISABLE_AUTO_UPDATE=true
        timeout -k 2 25 /usr/bin/python3 -I - 2>/dev/null <<'PYTHON'
        import email.utils, hashlib, json, os, re, selectors, subprocess

        def read_cli():
            cmd = [os.path.expanduser("~/.local/bin/agy"), "--log-file", "/dev/stderr",
                   "--output-format", "json", "-p", "/usage"]
            with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE) as proc, selectors.DefaultSelector() as streams:
                out, log = bytearray(), bytearray()
                streams.register(proc.stdout, selectors.EVENT_READ, out)
                streams.register(proc.stderr, selectors.EVENT_READ, log)
                try:
                    while streams.get_map():
                        for key, _ in streams.select():
                            chunk = os.read(key.fd, 65536)
                            if not chunk:
                                streams.unregister(key.fileobj)
                                continue
                            key.data.extend(chunk)
                            if len(key.data) > 1048576:
                                raise ValueError()
                            if b"Authentication required" in log:
                                return 1, "", log.decode(errors="replace")
                    return proc.wait(), out.decode(), log.decode(errors="replace")
                finally:
                    if proc.poll() is None:
                        proc.kill()

        def failure(text):
            if re.search(r"VALIDATION_REQUIRED|verify your account to continue|please verify your account", text, re.I):
                return {"error":"verificationRequired"}
            if re.search(r"PERMISSION_DENIED|TOS_VIOLATION|\b403\b", text, re.I):
                return {"error":"accessDenied"}
            if re.search(r"RESOURCE_EXHAUSTED|\b429\b", text, re.I):
                result = {"error":"rateLimited"}
                match = re.search(r"""retry-after["']?\s*[:=]\s*["']?([^\n\r"}]+)""", text, re.I)
                if match:
                    value = match[1].strip()
                    if re.fullmatch(r"[0-9]{1,10}", value):
                        result["delay"] = int(value)
                    else:
                        try:
                            result["retry"] = int(email.utils.parsedate_to_datetime(value).timestamp())
                        except (ValueError, TypeError, OverflowError):
                            pass
                return result
            if re.search(r"Authentication required|Please sign in|not logged into Antigravity", text, re.I):
                return {"error":"signInRequired"}
            return {"error":"unavailable"}

        def response():
            status, out, log = read_cli()
            try:
                if status:
                    raise ValueError()
                data = json.loads(out)
                success = data["status"] == "SUCCESS" and data["command"]["name"] == "usage"
                if not success:
                    raise ValueError()
                groups = []
                for g in data["command"]["data"]["groups"]:
                    if g["name"] not in ("Gemini Models", "Claude and GPT models"):
                        continue
                    buckets = []
                    for item in g["buckets"]:
                        if item["id"] not in ("gemini-weekly","gemini-5h","3p-weekly","3p-5h"):
                            continue
                        fraction = item["remaining_fraction"]
                        if type(fraction) not in (int,float) or not 0 <= fraction <= 1:
                            raise ValueError()
                        b = {"id":item["id"], "remaining_fraction":fraction}
                        if item.get("disabled") is True:
                            b["disabled"] = True
                        reset = item.get("reset_time")
                        if reset is not None:
                            if not re.fullmatch(r"[0-9T:.Z+-]{1,40}", reset):
                                raise ValueError()
                            b["reset_time"] = reset
                        buckets.append(b)
                    groups.append({"name":g["name"], "buckets":buckets})
            except (ValueError, KeyError, TypeError):
                return failure(out + "\n" + log)
            accounts = set(re.findall(r"(?m)^I[0-9]{4} [0-9:.]+ +[0-9]+ server_oauth[.]go:[0-9]+\] OAuth: authenticated successfully as ([A-Za-z0-9.!#$%&'*+/=?^_{|}~-]+@[A-Za-z0-9-]+(?:[.][A-Za-z0-9-]+)+)[ \t]*\r?$", log))
            if len(accounts) != 1:
                return {"error":"accountUnverified"}
            account = accounts.pop()
            expected = "\##(digest)"
            if expected and hashlib.sha256(account.lower().encode()).hexdigest() != expected:
                return {"error":"accountUnverified"}
            return {"email":account,"status":"SUCCESS","command":{"name":"usage","data":{"groups":groups}}}

        try:
            print(json.dumps(response(), allow_nan=False))
        except Exception:
            print('{"error":"unavailable"}')
        PYTHON
        """##
    }

    static func fetchRemote(_ config: RemoteAccountConfiguration) -> QuotaFetchResult {
        guard config.valid else { return .failure(.init(.unavailable)) }
        let encoded = Data(remoteScript(expected: config.remoteEmail).utf8).base64EncodedString()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        task.arguments = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=yes", "-a", config.host,
                          "printf %s \(encoded) | base64 -d | bash"]
        return fetch(task: task, timeout: 38, remote: true)
    }

    private static func fetch(task: Process, timeout: TimeInterval, remote: Bool = false) -> QuotaFetchResult {
        // Agy writes the account to a diagnostic in the same process that reads quota.
        // Capture diagnostics in memory. Publish only the validated address and quota.
        let stdout = Pipe()
        let stderr = Pipe()
        task.standardOutput = stdout
        task.standardError = stderr
        task.standardInput = FileHandle.nullDevice
        let output = QuotaOutputBuffer()
        let diagnostics = QuotaOutputBuffer(stopOn: "Authentication required")
        stdout.fileHandleForReading.readabilityHandler = { output.drain($0) }
        stderr.fileHandleForReading.readabilityHandler = { diagnostics.drain($0) }
        defer {
            for pipe in [stdout, stderr] {
                pipe.fileHandleForReading.readabilityHandler = nil
                try? pipe.fileHandleForReading.close()
                try? pipe.fileHandleForWriting.close()
            }
        }
        do {
            try task.run()
            try? stdout.fileHandleForWriting.close()
            try? stderr.fileHandleForWriting.close()
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            while (task.isRunning || !output.finished || !diagnostics.finished)
                    && ProcessInfo.processInfo.systemUptime < deadline
                    && !output.overflow && !diagnostics.overflow && !diagnostics.matched {
                Thread.sleep(forTimeInterval: 0.02)
            }
            let completed = !task.isRunning && output.finished && diagnostics.finished
            if !completed, task.isRunning {
                kill(task.processIdentifier, SIGKILL)
            }
            task.waitUntilExit()
            guard !output.overflow, !diagnostics.overflow else { return failure(.init(.unavailable)) }
            let log = String(decoding: diagnostics.data, as: UTF8.self)
            let outputText = String(decoding: output.data, as: UTF8.self)
            let completedAt = Date()
            if remote {
                guard completed, task.terminationStatus == 0 else { return failure(.init(.unavailable)) }
                return decodeRemote(output.data, now: completedAt)
            }
            if diagnostics.matched || !completed || task.terminationStatus != 0 {
                return failure(classifyFailure(stdout: outputText, stderr: log, now: completedAt))
            }
            guard var quota = parse(output.data, fetchedAt: completedAt) else {
                return failure(classifyFailure(stdout: outputText, stderr: log, now: completedAt))
            }
            let accounts = Set(authenticatedAccount.matches(in: log, range: NSRange(log.startIndex..., in: log))
                .compactMap { Range($0.range(at: 1), in: log).map { String(log[$0]) } })
            if accounts.count == 1 { quota.accountEmail = accounts.first }
            return .success(quota)
        } catch {
            return failure(.init(.unavailable))
        }
    }

    static func decodeRemote(_ data: Data, now: Date) -> QuotaFetchResult {
        struct Reply: Decodable {
            let error: QuotaRefreshIssue?
            let email: String?
            let delay: Double?
            let retry: Double?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            return failure(.init(.unavailable))
        }
        if let issue = reply.error {
            let retry = reply.retry.map { Date(timeIntervalSince1970: $0) }
                ?? now.addingTimeInterval(reply.delay ?? 1800)
            return failure(.init(issue, retryAt: issue == .rateLimited ? retry : nil))
        }
        guard var quota = parse(data, fetchedAt: now) else { return failure(.init(.unavailable)) }
        guard let email = reply.email else {
            return failure(.init(.accountUnverified))
        }
        quota.accountEmail = email
        return .success(quota)
    }

    private static func failure(_ failure: QuotaRefreshFailure) -> QuotaFetchResult {
        logger.error("Quota refresh failed: \(failure.issue.rawValue, privacy: .public)")
        return .failure(failure)
    }

    static func classifyFailure(stdout: String, stderr: String, now: Date) -> QuotaRefreshFailure {
        let diagnostic = stdout + "\n" + stderr
        func contains(_ pattern: String) -> Bool {
            diagnostic.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }

        if contains(#"\bVALIDATION_REQUIRED\b|verify your account to continue|please verify your account"#) {
            return .init(.verificationRequired)
        }
        if contains(#"\bPERMISSION_DENIED\b|\b(?:HTTP(?:/[\d.]+)?|status|code)\b["\s:=]+403\b|\b403\s+(?:Forbidden|PERMISSION_DENIED)\b"#) {
            return .init(.accessDenied)
        }
        if contains(#"\bRESOURCE_EXHAUSTED\b|\b(?:HTTP(?:/[\d.]+)?|status|code)\b["\s:=]+429\b|\b429\s+Too Many Requests\b"#) {
            let retryAt = retryAfterDate(in: diagnostic, now: now) ?? now.addingTimeInterval(30 * 60)
            return .init(.rateLimited, retryAt: retryAt)
        }
        if contains(#"(?m)^(?:error: )?(?:Authentication required[.!]?|Please sign in[.!]?|You are not logged into Antigravity[.!]?)[ \t\r]*$"#) {
            return .init(.signInRequired)
        }
        return .init(.unavailable)
    }

    private static func retryAfterDate(in diagnostic: String, now: Date) -> Date? {
        let pattern = #"(?i)\bretry-after["']?\s*[:=]\s*["']?([^"\r\n}]+)"#
        let header = try! NSRegularExpression(pattern: pattern)
        guard let match = header.firstMatch(in: diagnostic, range: NSRange(diagnostic.startIndex..., in: diagnostic)),
              let range = Range(match.range(at: 1), in: diagnostic) else { return nil }
        let value = diagnostic[range].trimmingCharacters(in: .whitespacesAndNewlines)
        if let seconds = TimeInterval(value), seconds.isFinite, seconds >= 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }

    static func parse(_ data: Data, fetchedAt: Date) -> QuotaData? {
        do {
            let usageResponse = try JSONDecoder().decode(UsageResponse.self, from: data)
            guard usageResponse.status == "SUCCESS", usageResponse.command.name == "usage" else { return reject("invalid response envelope") }
            
            let bucketIDs = [
                "Gemini Models": ["gemini-weekly", "gemini-5h"],
                "Claude and GPT models": ["3p-weekly", "3p-5h"]
            ]
            let recognizedIDs = Set(bucketIDs.values.flatMap { $0 })
            var required = Set<String>()
            var buckets: [String: UsageBucket] = [:]
            for group in usageResponse.command.data.groups {
                let expected = bucketIDs[group.name] ?? []
                required.formUnion(expected)
                for bucket in group.buckets where recognizedIDs.contains(bucket.id) {
                    guard expected.contains(bucket.id), buckets[bucket.id] == nil,
                          let fraction = bucket.remaining_fraction, (0...1).contains(fraction) else {
                        return reject("invalid, duplicate or misplaced bucket")
                    }
                    if bucket.disabled == true {
                        guard bucket.id.hasSuffix("-5h") else { return reject("invalid disabled bucket") }
                    } else if bucket.reset_time == nil && fraction != 1 {
                        return reject("active bucket is missing reset time")
                    }
                    buckets[bucket.id] = bucket
                }
            }

            guard !required.isEmpty, Set(buckets.keys) == required else { return reject("incomplete quota group") }
            // The CLI can omit the deadline entirely for an exactly full bucket.
            // Use the existing no-reset sentinel, never an invented future deadline.
            func reset(_ bucket: UsageBucket?) -> String? {
                guard let bucket else { return nil }
                if bucket.disabled == true { return "" }
                return bucket.reset_time ?? (bucket.remaining_fraction == 1 ? QuotaPolicy.noResetTimestamp : nil)
            }
            let gemini5h = buckets["gemini-5h"]
            let claude5h = buckets["3p-5h"]
            let result = QuotaData(
                geminiWeeklyRemaining: buckets["gemini-weekly"]?.remaining_fraction,
                geminiWeeklyResetTime: reset(buckets["gemini-weekly"]),
                gemini5hRemaining: gemini5h?.remaining_fraction,
                gemini5hResetTime: reset(gemini5h),
                claudeWeeklyRemaining: buckets["3p-weekly"]?.remaining_fraction,
                claudeWeeklyResetTime: reset(buckets["3p-weekly"]),
                claude5hRemaining: claude5h?.remaining_fraction,
                claude5hResetTime: reset(claude5h),
                fetchedAt: fetchedAt, producerRevision: QuotaBuildIdentity.revision,
                gemini5hDisabled: gemini5h?.disabled, claude5hDisabled: claude5h?.disabled
            )
            guard result.isValid(at: fetchedAt) else { return reject("implausible quota snapshot") }
            return result
        } catch {
            return reject("JSON decoding failed")
        }
    }
}

private final class QuotaOutputBuffer {
    private let lock = NSLock()
    private let stopPattern: Data?
    private let stopLine: Data?
    private var bytes = Data()
    private var foundPattern = false

    init(stopOn text: String? = nil) {
        stopPattern = text.map { Data($0.utf8) }
        stopLine = text.map { Data(("\n" + $0).utf8) }
    }

    var matched: Bool { lock.lock(); defer { lock.unlock() }; return foundPattern }
    private var exceeded = false
    private var eof = false
    var finished: Bool { lock.lock(); defer { lock.unlock() }; return eof }
    var data: Data { lock.lock(); defer { lock.unlock() }; return bytes }
    var overflow: Bool { lock.lock(); defer { lock.unlock() }; return exceeded }

    func drain(_ handle: FileHandle) {
        lock.lock(); defer { lock.unlock() }
        guard !eof else { return }
        let chunk = handle.availableData
        if chunk.isEmpty { eof = true }
        appendLocked(chunk)
    }

    private func appendLocked(_ data: Data) {
        if bytes.count + data.count > 1_048_576 { exceeded = true }
        guard !exceeded else { return }
        bytes.append(data)
        if let stopPattern, let stopLine, !foundPattern {
            foundPattern = bytes.starts(with: stopPattern) || bytes.range(of: stopLine) != nil
        }
    }
}
