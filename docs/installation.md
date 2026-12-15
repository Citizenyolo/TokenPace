# Installing, updating and removing TokenPace

See [architecture](architecture.md) for runtime behavior and
[Contributing](../CONTRIBUTING.md) for isolated builds and tests.

## Requirements

- macOS **14.0 (Sonoma) or newer**; project supports Apple Silicon and Intel.
- **Full Xcode**, first-launch setup completed and selected under Xcode Settings >
  Locations > Command Line Tools. Standalone Command Line Tools do not supply
  `xcodebuild`; see [Apple's selection guide](https://developer.apple.com/documentation/xcode/configuring-command-line-tools-settings).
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

Add **TokenPace** from the desktop or Notification Center widget gallery.
Medium shows Gemini and large shows both model groups. The installer replaces the
local build and restarts the per-user LaunchAgent, which starts at login.
See [build without installing](../CONTRIBUTING.md#build-without-installing).

## Optional second account over SSH

Without this setup, TokenPace remains a single-account widget and has no account
arrows. To track a second account, TokenPace needs one remote Linux-compatible
host reachable using non-interactive SSH and the existing user account:

1. Install and sign in to `~/.local/bin/agy` independently on the Mac and the
   remote host. The remote host also needs `bash`, `base64`, `timeout`, `mktemp`,
   `chmod`, `cp` and `rm` on its standard PATH, plus Python 3.9+ at `/usr/bin/python3`.
2. Set up SSH keys and host-key trust normally, then verify that
   `ssh -o BatchMode=yes user@host 'test -x "$HOME/.local/bin/agy"'` succeeds
   without prompts. Replace `user@host` with your own SSH destination. The
   destination format is `user@host`, using letters, digits, dots, underscores
   or hyphens; SSH aliases can be used as the host.
3. Create `~/Library/Application Support/TokenPace/accounts.json` with owner-only
   permissions and your SSH destination, for example:

   ```bash
   (umask 077; mkdir -p "$HOME/Library/Application Support/TokenPace"; \
     printf '%s\n' '{"host":"user@host"}' > "$HOME/Library/Application Support/TokenPace/accounts.json"; \
     chmod 600 "$HOME/Library/Application Support/TokenPace/accounts.json")
   ```

   To bind each source to a specific identity, include both email addresses in that private file.

   ```json
   {"host":"user@host","localEmail":"mac@example.org","remoteEmail":"pi@example.org"}
   ```

   Use distinct addresses. Once enabled, missing or broken pins block refresh. To intentionally return to unpinned mode, remove both fields and run `defaults delete io.github.citizenyolo.TokenPace requireAccountPins` before restarting. Never commit this file.

4. Restart the existing daemon to load the configuration:

   ```bash
   launchctl kickstart -k "gui/$(id -u)/io.github.citizenyolo.TokenPaceDaemon"
   ```

Select a source with the arrows and press the circular arrow in the top-right
corner. The arrows only change the view and are hidden if both snapshots
identify the same email. To disable SSH, clear any pin requirement as above, remove `accounts.json` and restart
the daemon.

## Troubleshooting and acceptance

- **Build tools:** check `xcodebuild -version`, `xcode-select -p` and
  `xcodegen --version`; select full Xcode, not standalone Command Line Tools.
- **Unavailable/stale:** verify the CLI path and authentication. A manual
  `~/.local/bin/agy --output-format json -p /usage` contacts the service. Check
  SSH batch access and remote dependencies for the second source. Do not share
  keys or private data in public diagnostics.
- **Daemon:** inspect `launchctl print "gui/$(id -u)/io.github.citizenyolo.TokenPaceDaemon"`.
- **Old widget:** compare `TokenPaceSourceRevision` in both installed bundles
  to the build you installed. `producerRevision` identifies the last read and
  can differ until the next successful manual refresh. WidgetKit redraw may be delayed. For size changes, increment both build versions
  and verify the system descriptor; timeline refresh alone is insufficient.
- **Paused refresh:** resolve verification, permission or sign-in errors in Agy.
  For rate limits, wait until the displayed deadline. A new press is required.

## Uninstall

Remove the widget from the desktop or Notification Center and unload the
LaunchAgent before removing the app. Cache removal is optional.

```bash
set -e

# Unload the daemon before removing the app.
SERVICE_TARGET="gui/$(id -u)/io.github.citizenyolo.TokenPaceDaemon"
if launchctl print "$SERVICE_TARGET" &>/dev/null; then
    launchctl bootout "$SERVICE_TARGET"
fi

rm -f ~/Library/LaunchAgents/io.github.citizenyolo.TokenPaceDaemon.plist

killall TokenPace 2>/dev/null || true
killall TokenPaceExtension 2>/dev/null || true

rm -rf ~/Applications/TokenPace.app

# Optional: remove widget cache and private second-account configuration.
# rm -rf ~/Library/Containers/io.github.citizenyolo.TokenPaceExtension
# rm -rf ~/Library/Application\ Support/TokenPace
```
