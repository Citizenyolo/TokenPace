# Installing, updating and removing TokenPace

See [architecture](architecture.md) for runtime behavior and
[Contributing](../CONTRIBUTING.md) for isolated builds and tests.

## Requirements

- macOS **14.0 (Sonoma) or newer**; project supports Apple Silicon and Intel.
- **Full Xcode**, with its developer directory selected. Apple's standalone
  Command Line Tools package does not supply `xcodebuild`:
  see [Apple's command-line tool reference](https://developer.apple.com/documentation/xcode/xcode-command-line-tool-reference).
  Open Xcode and complete its first-launch setup, then select that installation
  under Xcode Settings > Locations > Command Line Tools. Apple's
  [selection guide](https://developer.apple.com/documentation/xcode/configuring-command-line-tools-settings)
  also documents `xcode-select`.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen); with Homebrew, run
  `brew install xcodegen`.
- An installed, authenticated Agy CLI executable at **`~/.local/bin/agy`**.
  The daemon uses this exact path, not a shell alias or another executable on `PATH`.

## Install or update

From a source checkout:

```bash
git clone https://github.com/Citizenyolo/TokenPace.git
cd TokenPace
./install.sh
```

For an existing checkout, select the desired revision and run `./install.sh`.
Builds without Git metadata use `unversioned`.

Add **TokenPace** from the desktop or Notification Center widget gallery. The
current extension provides a medium Gemini (Antigravity)-only widget and a large widget with
both model groups. Choose the size in the macOS widget gallery or the existing
widget's size menu. Its daemon starts at login through a
per-user LaunchAgent; the main app has no visible Dock/menu bar controls.

`Gemini Models` is the agentic Gemini quota reported by the Agy CLI. It is
separate from, and does not display, the Gemini chat quota of Google AI Pro.

Running the installer updates **the local installation**, replaces the existing
app and restarts its processes. It is not a build-only check. To inspect the build
without changing the installed app, follow the
[build-only commands](../CONTRIBUTING.md#build-without-installing).

## Installation sequence

[install.sh](../install.sh) generates the project, uses secure temporary staging
and stamps both targets with the source revision. It clears extended attributes,
ad-hoc signs the sandboxed extension and then the unsandboxed host, stops the
previous service, installs and registers the app, and writes and bootstraps the
per-user LaunchAgent. The host publishes quota into the extension container.
See [staging checks](../CONTRIBUTING.md#isolated-checks) and
[historical changes](../CHANGELOG.md). Notarized distribution requires separate
packaging and signing.

## Troubleshooting and acceptance

- **Build tools missing:** verify `xcodebuild -version`, `xcode-select -p` and
  `xcodegen --version`. If the installer mentions Command Line Tools, still select
  full Xcode as described above; that older error wording is incomplete.
- **Quota unavailable/stale:** confirm the CLI exists at the configured path and
  is authenticated. A manual `~/.local/bin/agy --output-format json -p /usage`
  tests the integration but can contact the upstream service. Do not share keys
  or conversation data in public diagnostics.
- **Daemon state:** `launchctl print "gui/$(id -u)/io.github.citizenyolo.TokenPaceDaemon"`
  inspects the installed service without restarting it.
- **Old or mismatched widget:** compare `TokenPaceSourceRevision` in the installed
  app and extension Info.plist with `producerRevision` in the widget's `quota.json`.
  Check snapshot age and WidgetKit timeline logs, allowing for redraw scheduling.
  Adding a supported size also changes the WidgetKit descriptor: increment the
  host and extension `CURRENT_PROJECT_VERSION` together when shipping such a
  change, then verify the system's descriptor lists the new family. A successful
  timeline refresh alone does not prove the size menu has refreshed.
- **Network recovery:** use the [repeatable installed test](validation/issue-2.md#repeatable-installed-test-protocol).
  Offline detection and file publication alone do not prove server-side freshness.

## Uninstall

Unload the KeepAlive service before deleting its app so it cannot respawn. These
commands remove the installed daemon and app; the optional final command removes
cached widget data. Remove the visible widget from the desktop/Notification Center
as well.

```bash
set -e

# 1. Unload the daemon by service identity
SERVICE_TARGET="gui/$(id -u)/io.github.citizenyolo.TokenPaceDaemon"
if launchctl print "$SERVICE_TARGET" &>/dev/null; then
    launchctl bootout "$SERVICE_TARGET"
fi

# 2. Remove the LaunchAgent plist
rm -f ~/Library/LaunchAgents/io.github.citizenyolo.TokenPaceDaemon.plist

# 3. Ensure all processes are fully stopped
killall TokenPace 2>/dev/null || true
killall TokenPaceExtension 2>/dev/null || true

# 4. Delete the application
rm -rf ~/Applications/TokenPace.app

# 5. (Optional) Remove widget sandbox data, including cached quota.json
# rm -rf ~/Library/Containers/io.github.citizenyolo.TokenPaceExtension
```
