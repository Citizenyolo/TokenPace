import WidgetKit
import AppIntents
import SwiftUI

private enum AccountSelection {
    static var directory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents") }
    static var state: AccountViewState {
        let local = QuotaStore(fileURL: directory.appendingPathComponent("quota.json")).read()
        let remote = QuotaStore(fileURL: directory.appendingPathComponent("quota-remote.json")).read()
        let configured = FileManager.default.fileExists(atPath: directory.appendingPathComponent("remote-enabled").path)
        return AccountViewState(local: local, remote: remote, remoteConfigured: configured,
                                preferRemote: UserDefaults.standard.bool(forKey: "showRemote"))
    }
    static var remoteHost: String? {
        try? String(contentsOf: directory.appendingPathComponent("remote-enabled"), encoding: .utf8)
    }

    static func entry(at date: Date, state: AccountViewState, refresh: QuotaRefreshState?) -> SimpleEntry {
        SimpleEntry(date: date, data: state.selected, source: state.selectedSource,
                    canSelectSource: state.canSelectSource, refresh: refresh)
    }
}

struct SwitchAccountIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch account"
    func perform() async throws -> some IntentResult {
        let selection = AccountSelection.state
        if selection.canSelectSource {
            UserDefaults.standard.set(selection.selectedSource == .local, forKey: "showRemote")
        }
        return .result()
    }
}

struct RefreshQuotaIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh quota"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Remote account")
    var remote: Bool

    init() {}
    init(source: QuotaSource) { remote = source == .remote }

    func perform() async throws -> some IntentResult {
        let source: QuotaSource = remote ? .remote : .local
        let host = remote ? AccountSelection.remoteHost : nil
        let files = QuotaRefreshFiles(directory: AccountSelection.directory, source: source)
        try files.requestRefresh(at: Date(), remoteHost: host)
        return .result()
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> SimpleEntry {
        SimpleEntry(date: Date(), data: QuotaData(
            geminiWeeklyRemaining: 0.8651, geminiWeeklyResetTime: "2026-10-01T15:10:55Z",
            gemini5hRemaining: 0.9199, gemini5hResetTime: "2026-09-30T18:09:47Z",
            claudeWeeklyRemaining: 0.7891, claudeWeeklyResetTime: "2026-10-01T15:10:13Z",
            claude5hRemaining: 1.0, claude5hResetTime: "2026-09-30T18:15:26Z",
            accountEmail: "name@example.com"
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> ()) {
        if context.isPreview { completion(placeholder(in: context)); return }
        let selection = AccountSelection.state
        let refresh = QuotaRefreshFiles(directory: AccountSelection.directory, source: selection.selectedSource).state
            .readJSON(QuotaRefreshState.self)
        completion(AccountSelection.entry(at: Date(), state: selection, refresh: refresh))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> ()) {
        let selection = AccountSelection.state
        let refresh = QuotaRefreshFiles(directory: AccountSelection.directory, source: selection.selectedSource).state
            .readJSON(QuotaRefreshState.self)
        let transitions = [refresh?.failure?.retryAt, refresh?.progressDeadline].compactMap { $0 }
        let entries = QuotaPolicy.timelineDates(for: selection.selected, transitions: transitions, now: Date()).map {
            AccountSelection.entry(at: $0, state: selection, refresh: refresh)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let data: QuotaData?
    var source: QuotaSource = .local
    var canSelectSource = false
    var refresh: QuotaRefreshState?
}

struct PacingIndicator: View {
    let isFresh: Bool
    let cachedPercentage: Double
    let resetTimeString: String
    let currentDate: Date
    let cycleDurationSeconds: TimeInterval
    
    var indicatorText: (String, Color)? {
        guard isFresh, let cycleEnd = QuotaPolicy.resetDate(resetTimeString) else { return nil }

        if currentDate >= cycleEnd {
            return nil // Data is stale; do not imply pacing from expired data
        }
        
        let cycleStart = cycleEnd.addingTimeInterval(-cycleDurationSeconds)
        let timeElapsed = currentDate.timeIntervalSince(cycleStart)
        
        let actualPct = cachedPercentage
        
        let idealPct: Double
        if timeElapsed >= cycleDurationSeconds || timeElapsed <= 0 {
            idealPct = 1.0
        } else {
            idealPct = 1.0 - (timeElapsed / cycleDurationSeconds)
        }
        
        let deviation = actualPct - idealPct
        let deviationInt = Int(round(deviation * 100))
        
        let color: Color
        if deviationInt > 2 {
            color = .green
        } else if deviationInt < -2 {
            color = .red
        } else {
            color = .blue
        }
        
        let sign = deviationInt > 0 ? "+" : ""
        return ("\(sign)\(deviationInt)%", color)
    }

    var body: some View {
        if let info = indicatorText {
            Text(info.0).foregroundColor(info.1).bold()
        } else {
            EmptyView()
        }
    }
}

struct TokenPaceEntryView : View {
    @Environment(\.widgetFamily) private var family
    var entry: Provider.Entry
    
    // M1 Fix: strictly conservative reset text. Never fabricate availability.
    func formatRefreshText(from dateString: String, currentDate: Date) -> (String, Color) {
        guard let targetDate = QuotaPolicy.resetDate(dateString) else {
            return ("Unknown reset time", .secondary)
        }
        
        let timeInterval = targetDate.timeIntervalSince(currentDate)
        
        if timeInterval <= 0 {
            return ("Data stale", .secondary)
        }
        
        let totalHours = Int(timeInterval) / 3600
        let minutes = (Int(timeInterval) % 3600) / 60
        
        if totalHours >= 24 {
            let days = totalHours / 24
            let remainingHours = totalHours % 24
            let dayString = days == 1 ? "day" : "days"
            
            if remainingHours > 0 {
                return ("Resets in \(days) \(dayString) \(remainingHours)h \(minutes)m", .green)
            } else {
                return ("Resets in \(days) \(dayString) \(minutes)m", .green)
            }
        } else if totalHours > 0 {
            return ("Resets in \(totalHours)h \(minutes)m", .green)
        } else {
            return ("Resets in \(minutes)m", .green)
        }
    }

    var body: some View {
        let data = entry.data.flatMap { $0.isValid(at: $0.fetchedAt ?? entry.date) ? $0 : nil }
        return VStack(alignment: .leading, spacing: 0) {
            if let data {
                VStack(alignment: .leading, spacing: 10) {
                    quotaSection("GEMINI MODELS", group: data.gemini, data: data)
                    if family != .systemMedium {
                        quotaSection("CLAUDE MODELS", group: data.claude, data: data)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No quota snapshot yet").padding(.trailing, 24)
            }
        }
        .font(.system(size: family == .systemMedium ? 13 : 14, weight: .regular, design: .monospaced))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.top, family == .systemMedium ? 3 : 16)
        .padding(.bottom, family == .systemMedium ? 8 : 16)
        .foregroundColor(.primary)
        .overlay(alignment: .topTrailing) {
            Button(intent: RefreshQuotaIntent(source: entry.source)) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Refresh quota")
            .disabled(entry.refresh?.isRefreshing(at: entry.date) == true
                      || entry.refresh?.failure?.retryAt.map { $0 > entry.date } == true)
            .padding(.top, family == .systemMedium ? 3 : 8)
            .padding(.trailing, 8)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    if let status = refreshStatus {
                        Text(verbatim: status).foregroundStyle(.orange)
                    }
                    if let updated = data?.fetchedAt {
                        Text("Read \(updated.formatted(.dateTime.month(.abbreviated).day().hour().minute().second()))")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 10, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

                if data?.accountEmail != nil || entry.canSelectSource {
                    HStack(spacing: 4) {
                        if entry.canSelectSource {
                            Button(intent: SwitchAccountIntent()) { Image(systemName: "chevron.left") }
                                .buttonStyle(.plain).accessibilityLabel("Switch account")
                        }
                        Text(verbatim: data?.accountEmail ?? (entry.source == .remote ? "Remote account" : "Local account"))
                            .font(.system(size: family == .systemMedium ? 13 : 14, weight: .bold, design: .monospaced))
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.01)
                            .truncationMode(.middle)
                            .privacySensitive()
                            .frame(maxWidth: .infinity, alignment: .center)
                        if entry.canSelectSource {
                            Button(intent: SwitchAccountIntent()) { Image(systemName: "chevron.right") }
                                .buttonStyle(.plain).accessibilityLabel("Switch account")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, family == .systemMedium ? 2 : 11)
        }
    }

    private var refreshStatus: String? {
        guard let state = entry.refresh else { return nil }
        if state.isRefreshing(at: entry.date) { return "Refreshing…" }
        switch state.failure?.issue {
        case .verificationRequired: return "Verification required – paused"
        case .accessDenied: return "Access denied – paused"
        case .signInRequired: return "Sign in required"
        case .rateLimited:
            if let retryAt = state.failure?.retryAt, retryAt > entry.date {
                return "Rate limited until \(retryAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))"
            }
            return "Ready for manual retry"
        case .accountUnverified: return "Account could not be verified"
        case .unavailable: return "Refresh failed"
        case nil: return state.inProgress ? "Refresh interrupted" : nil
        }
    }

    private func quotaSection(_ title: String, group: QuotaGroup?, data: QuotaData) -> some View {
        VStack(alignment: .leading, spacing: family == .systemMedium ? 2 : 5) {
            if let group {
                let fresh = data.isFresh(group, at: entry.date)
                Text(fresh ? title : title + " · STALE").bold().underline().frame(maxWidth: .infinity, alignment: .center)
                quotaRow("5 Hour Limit", remaining: group.fiveHourRemaining, reset: group.fiveHourReset,
                         duration: 5 * 3600, fresh: fresh, disabled: group.fiveHourDisabled)
                quotaRow("Weekly Limit", remaining: group.weeklyRemaining, reset: group.weeklyReset,
                         duration: 7 * 24 * 3600, fresh: fresh)
            } else {
                Text(title).bold().underline().frame(maxWidth: .infinity, alignment: .center)
                Text("Quota unavailable").foregroundColor(.secondary)
            }
        }
    }

    private func quotaRow(_ title: String, remaining: Double, reset: String,
                          duration: TimeInterval, fresh: Bool, disabled: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Grid(alignment: .trailing, horizontalSpacing: 0, verticalSpacing: 2) {
                GridRow {
                    Text("  " + title).bold().gridColumnAlignment(.leading)
                    PercentageColumn {
                        PacingIndicator(isFresh: fresh && !disabled, cachedPercentage: remaining,
                                        resetTimeString: reset, currentDate: entry.date, cycleDurationSeconds: duration)
                    }
                }
                GridRow {
                    HStack(spacing: 0) {
                        Text("  [")
                        QuotaBar(percentage: disabled ? 0 : remaining).opacity(disabled ? 0.4 : 1)
                        Text("] ")
                    }
                    PercentageColumn {
                        Text(disabled ? "N/A" : String(format: "%.0f%%", remaining * 100)).foregroundColor(.primary).bold()
                    }
                }
            }
            let refreshInfo = if disabled {
                ("Weekly limit reached", Color.red)
            } else if QuotaPolicy.isCleanWindow(remaining: remaining, reset: reset) {
                ("Clean Window", Color.green)
            } else {
                formatRefreshText(from: reset, currentDate: entry.date)
            }
            Text(fresh ? "  " + refreshInfo.0 : "  Data stale").foregroundColor(fresh ? refreshInfo.1 : .secondary)
        }
    }
}

@main
struct TokenPaceExtension: Widget {
    let kind: String = "TokenPaceExtension"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            TokenPaceEntryView(entry: entry)
                .containerBackground(Color(NSColor.windowBackgroundColor), for: .widget)
        }
        .configurationDisplayName("TokenPace")
        .description("Gemini quotas in medium and Gemini and Claude quotas in large.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// One monospaced column for both metrics: their percent signs share the same x position.
private struct PercentageColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Text("-100%")
            .hidden()
            .accessibilityHidden(true)
            .overlay(alignment: .trailing) { content }
    }
}

struct QuotaBar: View {
    let percentage: Double
    let totalBlocks = 25
    
    var body: some View {
        let filled = Int(round(percentage * Double(totalBlocks)))
        let empty = totalBlocks - filled
        let filledStr = String(repeating: "█", count: max(0, filled))
        let emptyStr = String(repeating: "░", count: max(0, empty))
        
        let barColor: Color = {
            if percentage >= 0.50 { return .green }
            else if percentage >= 0.25 { return .yellow }
            else { return .red }
        }()
        
        HStack(spacing: 0) {
            Text(filledStr).foregroundColor(barColor)
            Text(emptyStr).foregroundColor(.gray.opacity(0.5))
        }
    }
}
