# Mantle

My own menu bar toolkit for macOS. Native SwiftUI, Apple materials and SF Symbols, and every
visual detail comes from one theme you can change.

Requires macOS 14 Sonoma or newer. Built and tested on Apple Silicon.

## What it does

| Feature | What you get | Permission |
| --- | --- | --- |
| System monitor | CPU (with history graph), memory like Activity Monitor, startup disk, network speed, local IP, battery health and cycles. Optional readouts in the menu bar. | None |
| Fans and temperatures | Every SMC temperature sensor grouped into CPU, GPU, memory, storage and battery. Live fan RPM. Fan control with profiles Automatic, Quiet, Balanced, Cool, Max and Manual. Show speeds in RPM or %, and set each fan's manual speed separately. | Reading: none. Changing fans: the fan helper (see below) |
| Clipboard history | Text, links and files. Search (ignores case and accents), pin, delete, click to paste back. Floating picker on ⌃⌥V. Paste as plain text. Auto-clear after a delay or on sleep and lock. Never records password-manager copies. | Accessibility, only for paste-into-app |
| Clean links | Strips `utm_*`, `fbclid`, `gclid`, YouTube `si` and other trackers, on demand (⇧⌃⌥L) or automatically on copy. | None |
| Window snapping | Halves, quarters, thirds, two-thirds, maximize, almost maximize, center, move to next or previous display, restore. Optional gap between windows. | Accessibility |
| Keep awake | 15 min to 4 h, or until you stop it. Optionally keeps the display on. ⇧⌃⌥A toggles it. | None |
| Quick toggles | Dark mode, desktop icons, hidden files, lock screen, sleep display, empty Trash (asks first). | Automation (System Events, Finder) the first time |
| Quit apps | See open apps, quit one, all, or all but the front app. Finder and Mantle are never quit. | None |
| Scratchpad | Up to 20 tabs of notes, saved as you type. | None |
| Color picker | Pick any pixel on screen and copy it as HEX, RGB, HSL or SwiftUI code (⇧⌃⌥P). | None |
| Alerts | Notifications for sustained CPU load, memory, low disk, low battery (not while plugged in) and high temperature. Each has a threshold, a "for at least" duration and a cooldown. | Notifications |

Every feature can be switched off and reordered in **Settings > General**. Switched-off features
stop running and disappear from the panel.

### Default shortcuts

All of them can be changed or cleared in **Settings > Shortcuts** (click, then press the new keys).

| | |
| --- | --- |
| ⌃⌥ ← → ↑ ↓ | Left, right, top, bottom half |
| ⌃⌥ U I J K | Top left, top right, bottom left, bottom right |
| ⌃⌥ D F G | Left, center, right third |
| ⌃⌥ E T | Left, right two thirds |
| ⌃⌥ ↩ / ⇧⌃⌥ ↩ | Maximize / almost maximize |
| ⌃⌥ C | Center |
| ⌃⌥⌘ ← → | Previous / next display |
| ⌃⌥ ⌫ | Restore the window's previous size |
| ⌃⌥ V | Clipboard picker |
| ⇧⌃⌥ A, P, L | Keep awake, pick color, clean link |

## Install

Open Terminal and run:

```sh
curl -fsSL https://raw.githubusercontent.com/louischarlesgendron-pixel/mantle/main/scripts/install.sh | bash
```

This downloads the latest release, checks its checksum and signature, puts `Mantle.app` in
`/Applications` (or `~/Applications` if that isn't writable), and opens it. It never asks for
your password. Requires macOS 14 Sonoma or newer. Look for the grid icon in the menu bar.
To install a specific version: `MANTLE_VERSION=1.2.3` before `bash` in the command above.
To start Mantle at login: **Settings > General > Open Mantle at login**.

## Updating

Mantle updates itself. A few times a day it checks for a new version, and when one is out
a notice drops from the notch: **click it** and Mantle downloads the update, checks it,
swaps it in and reopens. Your settings, clipboard history and notes stay. To check right
away: **Settings > General > Check for Updates**.

Running the install command again also updates Mantle. Built it from a clone instead? The
same in-app update works, or `git pull && ./scripts/install-from-source.sh`.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/louischarlesgendron-pixel/mantle/main/scripts/uninstall.sh | bash
```

Add `-s -- --purge` after `bash` to also remove settings, clipboard history and notes. From a
clone, run `./scripts/uninstall.sh` or `./scripts/uninstall.sh --purge`.

If you installed the fan helper, the script prints the `sudo` commands to remove it.

## Releasing (maintainer)

Releases are signed with a Developer ID certificate and notarized by Apple, so they open with no
Gatekeeper warning. One-time setup on the Mac that publishes:

1. Xcode > Settings > Accounts, select the Cipher and Row team, **Manage Certificates**, click
   **+**, choose **Developer ID Application**. Only the account holder can do this.
2. Create an app-specific password at account.apple.com, then run
   `xcrun notarytool store-credentials mantle-notary --apple-id <apple id email> --team-id <TEAM ID>`.

Then, from a clean `main`:

```sh
./scripts/release.sh 0.2.0 --publish
```

**Without the developer account.** `./scripts/release.sh 0.2.0 --adhoc --publish` skips Developer
ID signing and notarization. The curl install above still works, because files downloaded with
`curl` aren't flagged by macOS. The differences for people using such a release:

- Downloading `Mantle.zip` in a browser and opening it is blocked by Gatekeeper.
- After each update, macOS asks again for Accessibility (window snapping, paste) and Screen
  Recording, and the fan helper needs one "Reconnect" click with the password. macOS ties these
  permissions to the app's signature, and an ad-hoc signature changes with every build.


That sets the version, builds, signs, notarizes, staples, zips, pushes the tag and creates the
GitHub release with `Mantle.zip` and `Mantle.zip.sha256`. Without `--publish` it builds
everything in `build/release/` and prints the commands to publish by hand. It also prints the
version and sha256 for the Homebrew cask template in `packaging/homebrew/mantle.rb`.

## Build from source

You need full Xcode (free on the Mac App Store). The Command Line Tools alone can't build it,
because SwiftUI's `@State` macros ship only with Xcode. The build script uses Xcode automatically
even if `xcode-select` points at the Command Line Tools. For plain `swift build` / `swift test`
in a terminal, run once: `sudo xcode-select -s /Applications/Xcode.app`.

```sh
git clone https://github.com/louischarlesgendron-pixel/mantle.git
cd mantle
./scripts/install-from-source.sh
```

That builds `build/Mantle.app`, copies it to `/Applications` and opens it. Look for the
grid icon in the menu bar. To start it at login: **Settings > General > Open Mantle at login**.

### Signing, and why Accessibility keeps asking

macOS ties the Accessibility permission to the app's code signature. An unsigned (ad-hoc) build
gets a new signature on every rebuild, so macOS forgets the permission each time.

Fix it once with a free Apple ID:

1. Open Xcode > Settings > Accounts, add your Apple ID.
2. Select it, click **Manage Certificates**, click **+**, choose **Apple Development**.
3. Run `./scripts/install-from-source.sh` again. The script finds that certificate automatically
   (`security find-identity -v -p codesigning` lists it). Grant Accessibility one last time.

### Gatekeeper

An app you build yourself on your own Mac is not quarantined, so Gatekeeper doesn't block it.
Releases from the install command are notarized, so they open normally. If you instead download the zipped app from a GitHub Actions run, macOS will say it "can't be
opened". Then either right-click the app > **Open** > **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Mantle.app
```

### Fan control helper (optional)

Reading temperatures and fan speeds needs nothing extra. Writing fan speeds needs root, so it
lives in a tiny separate helper that runs as a LaunchDaemon:

```sh
./scripts/build-app.sh                 # as yourself, not sudo
sudo ./scripts/install-fan-helper.sh   # asks for your admin password once
```

Then **Settings > Fans > Check Again**. What the helper will and won't do:

- It only accepts a speed inside each fan's own min and max, and only for fans the SMC reports.
- If Mantle stops sending its heartbeat for 15 seconds (quit, crash, hang), fans go back to automatic.
- If any CPU sensor reaches 98 °C, or temperatures can't be read, fans go back to automatic.
- When the helper itself stops (uninstall, shutdown, `launchctl bootout`), fans go back to automatic.
- On unknown hardware where the fan target key doesn't exist, it refuses instead of guessing.

Remove it any time with `sudo ./scripts/uninstall-fan-helper.sh`.

**M5 and newer chips:** Apple doesn't document the SMC. The keys used here (`F0Ac`, `F0Mn`, `F0Mx`,
`F0Tg`, `F0Md`/`F0md`, `Ftst`) are the community-known ones. On an M6 MacBook Pro, `swift run MantleDiag`
found one fan with `F0Ac`, `F0Mn`, `F0Mx`, `F0Tg` and a lowercase `F0md` mode key, and no `Ftst`.
Reading works; whether the SMC accepts writes on M6 is only known once the helper is installed.
The first time you try a fixed speed, watch the RPM in the Fans tab.

Apple Silicon fans stop completely when the Mac is cool. A curve point at 0% therefore means
"let macOS decide" (fan can stay off), not "minimum RPM".

`swift run MantleDiag` prints a read-only report of every sensor and fan key on your Mac.

## Make it look like yours

Open **Settings > Appearance**. Pick a preset (Standard, Glass, Graphite, Midnight, Paper,
Terminal) and change anything: accent, tint and its strength, light or dark, background material,
font (system, rounded, serif, monospaced), text size, panel and card corner radius, spacing,
padding, panel width, card borders, compact mode. The preview updates live.

Themes are plain JSON. **Export Theme…**, edit it in any text editor, **Import Theme…**:

```json
{
  "name": "Louis",
  "accent": { "red": 0.36, "green": 0.36, "blue": 0.9, "alpha": 1 },
  "tint": { "red": 0.04, "green": 0.06, "blue": 0.15, "alpha": 1 },
  "tintOpacity": 0.35,
  "material": "thin",
  "appearance": "dark",
  "font": "rounded",
  "baseFontSize": 13,
  "panelCornerRadius": 20,
  "cardCornerRadius": 14,
  "spacing": 10,
  "padding": 14,
  "panelWidth": 400,
  "showCardBorders": false,
  "compact": false
}
```

Any key you leave out keeps its default, and out-of-range numbers are clamped, so a typo can't
break the panel. `material` is one of `ultraThin`, `thin`, `regular`, `thick`, `ultraThick`, `solid`.

For deeper changes the code is laid out so the look is in one place:

- `Sources/MantleCore/Theme/Theme.swift`: the theme tokens and the presets.
- `Sources/Mantle/Components/ThemeSupport.swift`: the building blocks every screen uses
  (`Card`, `UsageBar`, `Ring`, `Sparkline`, `TileButton`, `PanelBackground`).
- `Sources/Mantle/Views/`: one file per page.

## How it's built

```
Sources/
  MantleCore/      Pure Swift feature logic. No AppKit. Fully unit tested.
  MantleSystem/    Thin adapters to macOS: Mach and sysctl stats, IOKit power and battery,
                   NSPasteboard, Accessibility, Carbon hot keys, AppleScript, the SMC.
  CSMC/            ~150 lines of C that talk to the AppleSMC driver.
  Mantle/          The SwiftUI menu bar app.
  MantleFanHelper/ The optional root helper (XPC).
Tests/
  MantleCoreTests/    Logic tests: every feature's rules and edge cases.
  MantleSystemTests/  Integration tests that call the real macOS APIs.
```

Only public Apple APIs are used, except the SMC, which has no public API (every fan and
temperature app on the Mac uses the same driver interface).

### Run the tests

```sh
swift test
```

### What CI checks, and what it can't

Every push and pull request runs `.github/workflows/ci.yml` on a GitHub macOS runner:

- Builds everything, runs all unit tests and the macOS integration tests (real CPU, memory,
  disk and network sampling, real IOKit keep-awake assertions created and released, real
  pasteboard reads and writes including password-manager filtering and link cleaning, every
  AppleScript compiled, every shell command checked to exist).
- Builds the signed `.app`, launches it and checks it stays running, launches the fan helper
  and checks it doesn't crash.
- Uploads the zipped app as a build artifact.

CI can't check these, because a CI machine has no screen session you can click in, no
Accessibility or Automation permission, no battery, and no fans:

- Moving real windows, pasting into another app, Lock Screen.
- Dark mode and Empty Trash (need Automation approval).
- Battery readings, temperatures and fans (SMC tests skip when there is no SMC).
- Changing fan speeds (needs root and real fans).
- How it looks. That one is up to you.

The geometry, decisions and safety rules behind all of those are unit tested. The last step
of talking to the hardware is checked on your Mac.

## License

MIT, see `LICENSE`.
