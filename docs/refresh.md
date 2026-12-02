# Background refresh and WidgetKit

| Trigger | Schedule |
| --- | --- |
| Host startup or a usable network path returns | Immediate |
| First pending conversation-directory write | 3 seconds later |
| Successful publication | Next poll in 240 seconds |
| Earliest reported reset | Reset plus 60 seconds |
| Failure | Backoff of 10, 20, 40, 80, 160, then 300 seconds |
| No usable network path | Pause new invocations |

The coordinator checks deadlines every second on the main queue. A scheduled
read only starts when the network is usable and the previous read has ended.
The first activity event anchors the delay. Later events do not postpone it or
bypass backoff. Genuine network recovery resets backoff once. Responses spanning
a path loss are discarded. Shutdown invalidates pending work and stale callbacks.
On startup the host waits for the first usable path report.

## Coordination and failure boundaries

Agy print mode may start interactive OAuth when cached authentication fails.
TokenPace launches it through macOS `sandbox-exec`, blocking `/usr/bin/open`
and LaunchServices browser requests. The existing session and Keychain remain
available to Agy. A recognized sign-in request on stderr ends the fetch early.
To authenticate, open Agy interactively in Terminal.

The fetch drains stdout and stderr separately, with a 1 MiB cap per stream
and a 30-second process deadline. It only terminates the owned process.
Agy's `--log-file /dev/stderr` delivers diagnostics to the same subprocess pipe.
TokenPace extracts the email from one unambiguous successful OAuth identity
in that invocation and attaches it to the quota snapshot. An unknown identity
leaves valid quotas usable. The widget shows the email at the bottom, including
when those quotas become stale.
Unified logs use subsystem `io.github.citizenyolo.TokenPace`, category `quota`,
and fixed diagnostic messages. Raw CLI output and OAuth URLs stay out of those
logs. An invalid read or failed atomic write retains the old cache and enters
backoff. Publication success requests a widget reload.

## Why the timing values matter

Polling at 240 seconds leaves a nominal 60-second margin before the 300-second
age limit, including the bounded CLI call. WidgetKit can redraw later.
Reset-triggered polling waits 60 seconds before requesting authoritative values.
These are local policy values. A usable network path cannot prove the upstream
service is reachable.

## Widget timelines and build identity

The widget reads one snapshot per generated timeline, creates minute entries
for roughly two hours and inserts exact age and reset boundaries when they fall
inside the window. WidgetKit controls redraw and reload timing. The medium
widget shows Gemini. The large widget also shows Claude and GPT.
See [the installed verification protocol](validation/issue-2.md).

`install.sh` stamps both bundles via `TOKENPACE_SOURCE_REVISION`. Uncommitted
edits to the sources, build configuration, plists, entitlements or installer
add `-dirty`. Manual builds can set the same setting. The bundles store
`TokenPaceSourceRevision` in Info.plist and the published cache stores
`producerRevision`. Check those values plus WidgetKit timeline logs when
verifying a deployment.
