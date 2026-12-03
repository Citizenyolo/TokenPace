# TokenPace architecture

Updated 2026-12-03. See the [README](../README.md) for installation and widget use.

## Data flow and storage

1. The unsandboxed SwiftUI host runs as a LaunchAgent without a Dock icon, menu
   bar item or visible settings controls.
2. It observes writes to the conversation directories in
   `~/.gemini/antigravity-cli` and `~/.gemini/antigravity-ide`.
   Activity triggers refreshes. The host does not read conversation content.
3. The local coordinator invokes `~/.local/bin/agy --output-format json -p /usage`
   with the existing CLI session. Agy may contact its upstream services.
4. The host atomically replaces
   `~/Library/Containers/io.github.citizenyolo.TokenPaceExtension/Data/Documents/quota.json`
   and requests a timeline reload. The extension reads `Documents/quota.json`
   relative to its container home. An optional independent coordinator invokes
   the remote CLI via non-interactive SSH and writes `quota-remote.json`. Each
   successful invocation must identify its account when the remote source is
   configured. The widget shows arrows only for two distinct identified accounts;
   switching reads the existing snapshots and does not start a network request.
   See [second-account setup](installation.md#optional-second-account-over-ssh).

The owner-only cache stores reported quota pairs, `fetchedAt`, and optional
`accountEmail` and `producerRevision`. Codable dates are seconds since 2001-01-01 UTC. File
modification time helps trace writes. The timestamp inside the file controls age.
See [security boundaries](../SECURITY.md) and [signing](installation.md#installation-sequence).

## Response contract and freshness

A successful `/usage` result can contain either or both quota groups. Each
reported group needs its complete five-hour and weekly pair. A group absent
from a new response is unavailable, including after a CLI account change.
The widget checks reset expiry for each group. See [quota validation](quota-data.md).

### Weekly exhaustion and disabled five-hour buckets

The widget renders `N/A` for a five-hour bucket disabled by weekly exhaustion.
See [validation and display rules](quota-data.md#weekly-exhaustion-and-disabled-five-hour-buckets).

## Pacing calculation

The widget compares remaining allowance with a linear allowance over the
reported cycle. See [the formula and thresholds](quota-data.md#pacing-calculation).

## Refresh behavior

Each source has its own single-flight coordinator for startup, reset deadlines,
periodic polling and network recovery. Local conversation activity triggers the
local coordinator only. Background reads block macOS browser launch and
stop on the Agy sign-in prompt. See [scheduling and failure handling](refresh.md).

### Coordination and failure boundaries

See [read and publication boundaries](refresh.md#coordination-and-failure-boundaries).

### Why the timing values matter

See [polling and freshness margins](refresh.md#why-the-timing-values-matter).

## Widget timelines and build identity

See [WidgetKit timing and installed revision checks](refresh.md#widget-timelines-and-build-identity).

## Reset countdown interpretation and upstream limits

Agy can return a later reset deadline, so a displayed countdown can increase.
See [historical reset and offline observations](validation/architecture-history.md#reset-countdown-interpretation-and-upstream-limits).

## Validation and further review

See [isolated checks](../CONTRIBUTING.md#isolated-checks) and [installed runtime
validation](validation/issue-2.md). Entry points include the
[quota model](../Sources/Shared/QuotaModel.swift),
[fetcher](../Sources/TokenPace/QuotaFetcher.swift),
[coordinator](../Sources/TokenPace/QuotaRefreshCoordinator.swift),
[observer](../Sources/TokenPace/QuotaObserver.swift) and
[widget](../Sources/TokenPaceExtension/TokenPaceExtension.swift).

## Documentation audit corrections

See [historical documentation corrections](validation/architecture-history.md#documentation-audit-corrections).
