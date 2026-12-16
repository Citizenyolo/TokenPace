# Manual refresh and WidgetKit

The circular arrow in the top-right corner requests one read for the source
shown on the card. The local and SSH sources keep separate snapshots, refresh
state and in-flight work. The app checks for explicit requests in the shared
local directory. App and system startup, paging, reset, network and activity
events never request quota.

## Coordination and failure boundaries

The host consumes a request before launching the CLI and persists the attempt
before contacting the service. Missing, stale, future-dated, wrong-source and
overlapping requests cannot launch a fetch. A brief debounce protects against
repeated taps. Unreadable state blocks a launch. Nothing schedules a retry.

| Result | Widget behavior |
| --- | --- |
| `VALIDATION_REQUIRED`, permission denial or a sign-in prompt | Keeps the last snapshot and displays the reason, including across relaunch. Resolve the issue in Agy, then press refresh. |
| Rate limit | Keeps the last snapshot and blocks presses until a readable `Retry-After` deadline, or 30 minutes when the CLI exposes none. After the wait, a new tap is required. |
| Timeout, malformed response or missing identity in two-account mode | Keeps the last snapshot and reports the failure. |
| Successful read | Replaces the snapshot, clears the error and displays the new read time. |

Agy print mode can request interactive OAuth. The local process runs through
`sandbox-exec`, blocking browser opener and LaunchServices requests. Remote
checks use SSH batch mode with empty stdin and browser-opener wrappers. A
recognized sign-in prompt ends the fetch early. Open Agy interactively for
authentication when needed.

## Why the timing values matter

A request expires after 10 seconds. Each fetch drains stdout and stderr
separately, with a 1 MiB cap per stream and a 30-second local process deadline.
TokenPace accepts the account from an unambiguous authentication diagnostic in
that same invocation. The CLI's `agy usage --json` on the tested 1.5.29 hosts
returned quota without identity, so TokenPace uses the headless `/usage` path.
The SSH command runs an inline Python filter on the remote host. Only known
quota fields and the verified address, or a normalized error with optional
retry timing, return from Agy. With [account pins](installation.md#optional-second-account-over-ssh)
the remote filter checks a SHA-256 digest of the expected address. The Mac
checks both identities again before publication. A mismatch retains the old
snapshot. The check happens after the CLI request and cannot prevent that
request from using an incorrectly signed-in account. There is no login or
account switching logic in TokenPace.

Raw CLI diagnostics and OAuth URLs stay out of app logs. Unified logs use
subsystem `io.github.citizenyolo.TokenPace`, category `quota`.

## Widget timelines and build identity

The widget generates timeline entries from cached data, including reset and
refresh-state boundaries when applicable. WidgetKit controls redraw timing.
The medium widget shows Gemini. The large widget also shows Claude Models.

The host and extension store `TokenPaceSourceRevision` in their Info.plist.
The snapshot's `producerRevision` records the build that last wrote it. After
an idle upgrade the two bundles should show the new revision while the prior
snapshots retain their existing producer and timestamp. Use [isolated checks](../CONTRIBUTING.md#isolated-checks)
to verify refresh behavior without contacting Agy.
