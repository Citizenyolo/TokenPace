# Changelog

Release entries retain their historical wording. For current behavior and explicit
corrections to older parsing/observation descriptions, see the
[architecture audit notes](docs/architecture.md#documentation-audit-corrections).

## [1.4.1] - 2026-12-16

- Added optional per-source account pins and remote quota filtering. SSH reads now require Python 3.9+ on the remote host. See [installation](docs/installation.md#optional-second-account-over-ssh).

## [1.4.0] - 2026-12-11

### Added

- Top-right manual refresh for the displayed account and a last-read timestamp.
- Per-source refresh errors persist across restart. Rate limits block manual
  requests until the CLI's deadline or a 30-minute fallback.

### Fixed

- Accept missing reset times for exactly full quota buckets so those responses
  do not keep all quota groups stale.

### Changed

- Quota refresh is manual only. Startup, timeline changes, account navigation
  and network recovery no longer send quota requests.
- Show green `Clean Window` for full weekly quota with no reset deadline.

## [1.3.0] - 2026-12-03

### Added

- Track one local and one remote Agy CLI session over SSH, detecting each
  account from its own quota response. Switch cached views with widget arrows.
- Show arrows only when two distinct accounts have been identified; keep sources,
  refresh schedules and failure handling independent.

### Added

- Show the Google account used for the displayed Antigravity quota at the bottom
  of the medium and large widgets.

### Changed

- Label the large widget's third-party section `CLAUDE MODELS` and show the
  email address centered in blue, bold text sized to fit.
- Show green `Clean Window` for full five-hour quota without a reset deadline.

### Fixed

- Keep Gemini quotas fresh when Antigravity's `/usage` response omits Claude and GPT quotas. The large widget shows `Quota unavailable` for the missing group and clears its previous values.
- Track reset expiry per model group so an expired reset only marks the affected group stale.
- Block browser launches from background Agy quota checks and stop the check when Agy asks to sign in. To renew the session, open Agy in Terminal.

## [1.2.1] - 2026-11-25

### Fixed
- Accept the Unix epoch reset placeholder for full quota buckets so Claude/GPT
  placeholders cannot block Gemini refreshes. Show `100%` and `Unknown reset time`.
- Accept valid fractions for disabled five-hour buckets after weekly exhaustion,
  including 100% after a reset. Continue showing the disabled bucket as `N/A`.
- Give background Agy reads an empty stdin so prompts fail promptly.

## [1.2.0] - 2026-10-20

### Changed
- Rename the widget's Gemini group to `Gemini Models (Antigravity)` to distinguish the
  agentic Antigravity allowance from the separate Google AI Pro Gemini chat quota.
- Align pacing percentages directly above usage percentages in a shared trailing
  column, and remove the technical build footer from the widget. Build identities
  remain available in bundle metadata and the local quota snapshot.

### Fixed
- Increment the app/extension build version for the new medium family so macOS can
  invalidate the old large-only widget descriptor during registration.
- Accept explicitly disabled five-hour buckets after weekly exhaustion, so one
  exhausted model group cannot freeze all quota updates. Show `N/A` / `Weekly limit
  reached` without fabricating a reset or pacing; retain legacy cache compatibility.

### Added
- Medium widget size displaying the same Gemini quota block as large; large retains
  both model groups. Size selection does not require subscription/date detection.
- Regression coverage for the real exhausted-weekly CLI response, both model groups,
  strict invalid-state rejection, cache roundtrips and recovery to active quotas.
- Privacy-safe unified-log reasons for CLI and quota-response rejection.

See the [previous changelog](https://github.com/Citizenyolo/TokenPace/blob/bbb98348e9ba/CHANGELOG.md#112---2026-10-09)
for 1.1.2 and earlier.
