# TokenPace

TokenPace is a native macOS widget for Google Antigravity (Agy) quota. It shows
remaining five-hour and weekly allowances for **Gemini (Antigravity)** and **Claude**, plus
whether your usage is ahead of or behind an even allowance over each cycle.
The background app has no Dock or menu bar icon.

TokenPace is an independent open-source project, not affiliated with, endorsed
by or sponsored by Google. Google, Antigravity and Agy are trademarks of their
respective owners.

## Install

Requirements: **macOS 14 (Sonoma) or newer**, full **Xcode** installed and selected
for command-line builds, [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`), and an authenticated Agy CLI at `~/.local/bin/agy`.

```bash
git clone https://github.com/Citizenyolo/TokenPace.git
cd TokenPace
./install.sh
```

This builds and ad-hoc signs the app and extension, installs to
`~/Applications/TokenPace.app`, registers the widget and starts a login daemon.
Then add **TokenPace** from the macOS desktop or Notification Center widget gallery.
Choose **Medium** for Gemini (Antigravity) only, or **Large** for Gemini (Antigravity) and Claude.
For a versioned source install, check out [v1.4.1](https://github.com/Citizenyolo/TokenPace/releases/tag/v1.4.1)
before running `./install.sh`. To upgrade an existing checkout, fetch the tag
with `git fetch --tags`, then run `git checkout v1.4.1` and `./install.sh`.

Version 1.4.1 reads quota only when you press the **top-right circular arrow**.
Existing snapshots remain visible until a successful manual refresh.

## Optional second account

TokenPace can show one local Mac Agy session and one remote Agy session over
SSH. It detects each session's account from the CLI; the remote SSH destination
is configured manually. The arrows switch cached views without a query or account
login. They also let you select a configured source for its first refresh. A
single-account installation needs no additional configuration and shows no arrows.
Optional account pins bind each source to its expected email. Remote reads require
Python 3.9+ on the SSH host and filter quota output before transmission.

See [second-account setup](docs/installation.md#optional-second-account-over-ssh).

## Read the widget

- **Gemini Models** is the agentic Gemini allowance reported by Google
  Antigravity (Agy). It does **not** represent the separate Gemini chat allowance
  included with Google AI Pro.
- **5 Hour Limit** and **Weekly Limit** show remaining quota. Their reset
  countdowns come from Agy. A full five-hour or weekly bucket without a reset
  deadline shows green `Clean Window` and has no pacing indicator.
- **Pacing** compares remaining quota with an even allowance over the cycle:
  green above +2 percentage points, blue within ±2, red below −2, after rounding.
  It is not a measured tokens-per-minute burn rate or a time-left prediction.
- Use the **circular arrow** in the top-right corner to refresh the selected
  account. The widget shows the time of its last successful read. Startup, sleep
  or wake, network changes, account navigation and quota resets send no requests.
- **Data stale** means a reset indicated by the last read has expired or the
  last data could not be dated or validated. The previous percentages remain
  visible. Groups absent from a successful read show **Quota unavailable**.
- A verification, permission or sign-in error pauses the selected account and
  keeps its last snapshot. Resolve authentication in Agy before pressing refresh.
  A rate-limit response blocks refresh until the indicated waiting time elapses.
  The widget never retries on its own.
- The email address identifies the account Agy used for the displayed quota.
  If Agy cannot identify the account in single-account mode, the email is omitted.

macOS controls WidgetKit redraw timing, so countdowns and stale/recovery changes
can appear late. A new Agy response can move a reset deadline forward, even
without usage. Local read age does not prove server-side freshness, and changes
to Agy's JSON format can break parsing. See [technical details and limits](docs/architecture.md).

## Privacy

TokenPace stores quota, the displayed account email and refresh state in an
owner-only local cache. It delegates network quota retrieval to your authenticated
Agy CLI; an optional second CLI is invoked over SSH. TokenPace itself has no HTTP client.
See [data flow and storage](docs/architecture.md#data-flow-and-storage)
and the [security policy](SECURITY.md).

## Documentation and validation

| Guide | Contents |
| --- | --- |
| [Installation](docs/installation.md) | Setup, signing/registration, login daemon, troubleshooting and uninstall |
| [Architecture](docs/architecture.md) | Data contract, pacing formula, refresh rules, design rationale, build identity and limits |
| [Contributing](CONTRIBUTING.md) | Source layout, build-only workflow, isolated tests and GitHub Actions macOS CI |
| [Issue #2 validation](docs/validation/issue-2.md) | Dated evidence, tested revision, offline/reconnection protocol and unresolved upstream questions |
| [Changelog](CHANGELOG.md) | Release history |

[macOS CI](.github/workflows/macos-ci.yml) runs the isolated Swift and installer
checks. See the [Issue #2 record](docs/validation/issue-2.md) for historical
offline/reconnection testing.

## License

[MIT](LICENSE).
