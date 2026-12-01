# TokenPace architecture history

## Reset countdown interpretation and upstream limits

TokenPace copies successful CLI `reset_time` values; it does not invent or extend
them. Between reads, the widget counts down against the stored deadline. A later
response can provide a later deadline, so the five-hour countdown can return
toward five hours even without usage.

During **2026-10-09** acceptance, full reported availability initially showed
`4h 57m`, then later `4h 59m`; weekly countdowns decreased normally. A successful
snapshot placed both five-hour resets about five hours after `fetchedAt`, and
CodexBar also showed approximately five hours. The user ultimately confirmed
synchronization. This explains the display change but **does not establish the
backend's exact rolling/reset policy**. Preserve that distinction when changing
countdown or pacing logic. See the [dated observations](issue-2.md#reset-countdown-observations).

On **2026-10-07**, an isolated Agy CLI **1.3.1** probe with outbound internet denied
and localhost allowed returned an `ERROR` envelope with no quota, both before and
after an online `/usage` read. This supports that tested offline scenario only;
it does not establish every backend cache condition or future CLI behavior. The
CLI version used in the later installed acceptance was not independently reverified.
The macOS path guard additionally prevents responses spanning a path loss from
renewing freshness, but cannot detect every service-side cache condition.

Agy's CLI path and JSON contract are integration dependencies. Google/CLI changes
may break parsing or alter reset semantics. Local read age, path availability,
atomic storage and matching builds establish different facts; none substitutes
for a server observation timestamp that the current interface does not provide.

## Validation and further review

[Contributing](../../CONTRIBUTING.md#isolated-checks) describes deterministic production-code
checks with fixtures, an injected clock and fake executables, plus installer staging
and macOS CI. Covered cases include offline aging/recovery to actual fractions,
reset/event/poll/retry interactions, publication failure, idempotent lifecycle,
late responses, malformed/partial payloads and subprocess bounds. Isolated checks
do not invoke live Agy, alter installed caches, install/restart apps or change connectivity.

The [validation report](issue-2.md) preserves the tested full commit,
86 checks/typechecks/build evidence, dated file timestamps, approximately one-minute
stale and 30-second recovery observations, the repeatable protocol and its limits.
The report also preserves the CLI executable fingerprint and scoped cache-probe
method, the fresh/stale geometry measurement and the staging registration/signing
pitfalls recovered from implementation records. These are dated observations, not
universal macOS guarantees.

CI does not replace an installed runtime test; macOS redraw and upstream behavior
must still be observed separately.

## Documentation audit corrections

This guide preserves the detailed content moved out of the README during the
**2026-10-09** documentation audit. The [pre-audit README](https://github.com/Citizenyolo/TokenPace/blob/c58c3c5a962b52f2972056c307104ca46c57d821/README.md)
remains available in Git history. The following corrections are explicit so older
claims are not accidentally treated as current knowledge:

- **“Burn rate”** referred to linear pacing, not measured consumption over time.
- **“Xcode Command Line Tools”** was insufficient for app builds: full selected
  Xcode is required. See [installation requirements](../installation.md#requirements).
- The blanket **paid Developer Account restriction** was not established.
  This repo's unsandboxed host/sandboxed extension and ad-hoc signing describe its
  local setup, not a universal Apple limitation.
- The claimed **host and widget Documents copies** did not match the current
  publisher: it writes only the widget container cache.
- The old five-step **manual install** omitted extension signing and LaunchAgent
  creation/bootstrap. It has been replaced by the complete script's documented
  [sequence](../installation.md#installation-sequence), not silently retained as a working recipe.
- **“Completely local”** did not mean network-free: authenticated Agy quota reads
  can contact upstream services even though TokenPace has no HTTP client.

Historical release notes retain their original context; use this guide for current
behavior. In particular, older notes referred to SQLite observation, whereas the
current observer uses directory write notifications. The old description alone
does not establish which implementation was actually shipped at that time.
The v1.1.2 note about a modern Date parsing strategy does not describe the current
`QuotaPolicy.resetDate` implementation, which uses `ISO8601DateFormatter` with
fractional/nonfractional fallbacks. These historical descriptions are not evidence
of the current implementation.

## Weekly-exhaustion incidents

Agy 1.4.3 reported a disabled five-hour bucket without a reset on October 20,
2026. A later observation on October 21 showed a disabled fraction of one.
The old unconditional reset and zero-only checks each caused STALE. The
[exhausted](../../Tests/Fixtures/weekly-exhausted.json) and
[reset](../../Tests/Fixtures/weekly-exhausted-reset.json) fixtures preserve
the reports without account details. Their tests use a fixed observation date.
The observations date the reports. The first CLI release with this behavior
is unknown.
