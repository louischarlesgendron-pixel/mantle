<p align="center">
  <img src="docs/assets/banner.png" alt="Mantle: your Mac's notch, turned into a toolkit" width="100%">
</p>

<p align="center">
  <b>Free, open source, native.</b> One panel that drops out of your MacBook's notch with system stats,
  fan control, clipboard history, window snapping, screen capture and a dozen small tools.<br>
  macOS 14 Sonoma or newer · built and tested on Apple Silicon · MIT licensed
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#uninstall">Uninstall</a> ·
  <a href="#what-it-does">Features</a> ·
  <a href="#default-shortcuts">Shortcuts</a> ·
  <a href="#privacy-and-permissions">Privacy</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

---

## Install

Open **Terminal** and paste:

```sh
curl -fsSL https://raw.githubusercontent.com/louischarlesgendron-pixel/mantle/main/scripts/install.sh | bash
```

That's it. The script downloads the latest release, checks its checksum and that Mantle's developer team signed it, puts
`Mantle.app` in `/Applications` (or `~/Applications` if that isn't writable) and opens it.
It never asks for your password.

Then rest your pointer on the notch, or click the Mantle icon in the menu bar. On a Mac without
a notch, the menu bar icon is the way in.

- **A specific version:** `curl -fsSL …/install.sh | MANTLE_VERSION=1.2.3 bash` (1.1.4 or newer)
- **Start at login:** Settings > General > Open Mantle at login.
- **Prefer to build it yourself?** See [Build from source](#build-from-source).

## Updating

Mantle updates itself. A few times a day it checks for a new version, and when one is out a
notice drops from the notch: **click it** and Mantle downloads the update, checks it, swaps it in
and reopens. An **Update** button also waits in the panel until you do. Your settings, clipboard
history and notes stay. To check right away: **Settings > General > Check for Updates**.

Running the install command again also updates Mantle. Built it from a clone instead? The same
in-app update works (it installs the official release), or `git pull && ./scripts/install-from-source.sh`.

> **Heads-up:** releases are signed by Mantle's developer team but not notarized by Apple yet. The
> install command and in-app updates work normally; an app zip downloaded in a browser is blocked
> by macOS at first.

## Uninstall

<img src="docs/assets/manty-wave.png" alt="" width="96" align="right">

```sh
curl -fsSL https://raw.githubusercontent.com/louischarlesgendron-pixel/mantle/main/scripts/uninstall.sh | bash
```

That quits Mantle and removes the app. To also delete your settings, clipboard history and notes,
and reset Mantle's permissions:

```sh
curl -fsSL https://raw.githubusercontent.com/louischarlesgendron-pixel/mantle/main/scripts/uninstall.sh | bash -s -- --purge
```

From a clone: `./scripts/uninstall.sh` or `./scripts/uninstall.sh --purge`. If you installed the
optional fan helper, the script prints the two `sudo` commands that remove it; fans go back to
macOS control the moment it stops.

---

## What it does

| | Feature | What you get |
| --- | --- | --- |
| 🫧 | **Notch panel** | Opens from the notch on hover or click (your choice), with a springy drop-down. Liquid Glass on macOS 26, follows light and dark mode, with names under the icons if you want them. Choose which tiles and widgets are on the home screen and drag them into your order. |
| 📊 | **System and Activity** | CPU with history, memory like Activity Monitor, disk, network speed, battery health. Activity page lists what's using CPU, memory, GPU and energy. |
| 🌀 | **Fans and temperatures** | Every SMC temperature sensor. Fan profiles Automatic, Quiet, Balanced, Cool, Max and Manual, per-fan speed in RPM or %. |
| 📋 | **Clipboard history** | Text, links and files. Search, pin, click to paste back, floating picker on ⌃⌥V. Skips copies that apps mark as private and everything from the apps on your ignore list (common password managers by default). Can forget items after a while. |
| 🪟 | **Window snapping** | Halves, quarters, thirds, maximize, center, move between displays, restore. |
| 📸 | **Capture** | Screenshot, copy the text in any part of the screen (OCR), read QR codes. |
| 🎨 | **Color picker** | Pick any pixel, auto-copied as HEX, RGB, HSL or SwiftUI, with recent colors. |
| 🎵 | **Widgets** | Now Playing, sound, brightness, timer, keep awake, quick toggles (dark mode, hidden files, lock screen…). |
| 👆 | **Trackpad controls** | Hold Fn (or another key you pick) and the trackpad becomes controls. Slide an edge for volume, brightness, fans or a song, and move inward for finer changes. Slide from the middle around a wheel of your open apps and lift to switch. Tap a button to draw where a window goes, set a timer, or sign with your finger and paste it. Apps can have their own layout, such as tabs in a browser. The clicks you feel are adjustable, and there's an experimental scale. Off until you turn it on in Settings > Trackpad. |
| ✂️ | **Snippets and file shelf** | Saved text snippets; drop files on the notch to park them for later. |
| ⌨️ | **Command bar** | ⇧⌃⌥Space to jump to any page or action by typing. |
| 🔗 | **Clean links** | Strips `utm_*`, `fbclid`, `gclid` and other trackers, on demand or on copy. |
| 📝 | **Scratchpad** | Up to 20 tabs of notes, saved as you type. |
| 🔔 | **Alerts** | Sustained CPU, memory, low disk, low battery and high temperature, with thresholds and cooldowns. Click a notice to jump to its page. |

Every feature can be switched off and reordered in **Settings > General**. A switched-off feature
stops running and leaves the panel.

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
| ⇧⌃⌥ Space | Command bar |


## Privacy and permissions

Mantle has no account, no analytics and no server. The only network request it makes on its own
is the update check to GitHub's public releases API. Clipboard history and notes stay on
your Mac in `~/Library/Application Support/Mantle`.

macOS asks for a permission only when you first use a feature that needs it:

| Permission | Used for |
| --- | --- |
| Accessibility | Window snapping, pasting a clipboard item into the front app, trackpad controls |
| Screen Recording | Screenshot, copy text from screen, QR codes, color picker |
| Automation (System Events, Finder) | Dark mode, desktop icons, hidden files, empty Trash |
| Notifications | Alerts |

Everything else, including reading temperatures and fan speeds, needs nothing.

**Trackpad controls** read finger positions only while your chosen key is held or the sketch or scale
window is in front, and only to work what's on screen: nothing is saved, logged or sent. A sketch exists
only until you copy it or close it, and the copy is marked private so clipboard histories skip it. To notice the key, Mantle asks macOS for
modifier-key changes only, so what you type never reaches it. Buttons can run Mantle's own actions, press
one of a fixed list of shortcuts (such as New Tab) in the app in front, or
open an app you picked, never a command, a script or keys of someone else's choosing, and an imported settings file can't switch
the feature on or add an app you didn't choose. macOS has no public way to read the trackpad, so this uses a
private one; if a macOS update changes it, the feature switches itself off.

### Fan control helper (optional)

Reading temperatures and fan speeds needs nothing extra. **Changing** fan speeds needs root, so it
lives in a tiny separate helper. Install it from **Settings > Fans > Install Fan Helper…** (asks
for your admin password once), or from a clone with `sudo ./scripts/install-fan-helper.sh`.
What the helper will and won't do:

- It only accepts a speed inside each fan's own min and max, and only for fans the SMC reports.
- If Mantle stops sending its heartbeat for 15 seconds (quit, crash, hang), fans go back to automatic.
- If any CPU sensor reaches 98 °C, or temperatures can't be read, fans go back to automatic.
- When the helper stops (uninstall, shutdown), fans go back to automatic.
- On hardware where the fan target key doesn't exist, it refuses instead of guessing.

Apple Silicon fans stop completely when the Mac is cool, so a 0% curve point means "let macOS
decide", not "minimum RPM". `swift run MantleDiag` prints a read-only report of every sensor and
fan key on your Mac.

---

## Make it look like yours

Open **Settings > Appearance** and pick a panel style: **Liquid Glass** (clear controls floating over
your desktop, like Apple's Control Center), **Frost** (one frosted panel), **Control Center**,
**Island** or **Classic List**. Then pick a preset (Standard, Glass, Graphite, Midnight, Paper,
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

That builds `build/Mantle.app`, copies it to `/Applications` and opens it. Look for
Mantle in the notch or the menu bar. To start it at login: **Settings > General > Open Mantle at login**.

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
Releases from the install command open normally, because files downloaded with `curl` aren't quarantined. If you instead download the zipped app from a GitHub Actions run, macOS will say it "can't be
opened". Then either right-click the app > **Open** > **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Mantle.app
```

### Fan helper from source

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

Every push and pull request runs `.github/workflows/ci.yml` on GitHub's own macOS runners, with
read-only access to the repository.

- Builds everything and runs all unit tests plus the macOS integration tests (real CPU, memory,
  disk and network sampling, real IOKit keep-awake assertions, real pasteboard reads and writes
  including password-manager filtering and link cleaning, every AppleScript compiled).
- Builds the `.app` and checks it carries an icon macOS can read.
- On demand, launches the app and checks it stays up, and opens the panel for window checks.

CI can't check moving real windows, pasting into another app, Automation prompts, battery,
temperatures or fan writes, because a CI machine has no one to approve permissions and no
fans to spin. The geometry, decisions and safety rules behind all of those are unit tested;
the last step of talking to the hardware is checked by hand on a real Mac.

### Releasing

`release.sh` can sign with a Developer ID certificate and have Apple notarize the build, so it opens
with no Gatekeeper warning. This isn't set up yet; current releases use `--adhoc` (below). One-time setup on the Mac that publishes:

1. Xcode > Settings > Accounts, select the Cipher and Row team, **Manage Certificates**, click
   **+**, choose **Developer ID Application**. Only the account holder can do this.
2. Create an app-specific password at account.apple.com, then run
   `xcrun notarytool store-credentials mantle-notary --apple-id <apple id email> --team-id <TEAM ID>`.

Then, from a clean `main`:

```sh
./scripts/release.sh 0.2.0 --publish
```

**Without the developer account.** `./scripts/release.sh 0.2.0 --adhoc --publish` skips Developer
ID signing and notarization. It signs with your **Apple Development** certificate and stops if the
keychain has none, because Mantle only installs updates signed by its own team. The curl install
above still works, because files downloaded with `curl` aren't flagged by macOS. The differences
for people using such a release:

- Downloading `Mantle.zip` in a browser and opening it is blocked by Gatekeeper.
- With an Apple Development signature, permissions carry over from one update to the next. The
  app is identified by the developer team, so renewing the certificate doesn't change that.
  `release.sh` compares each build with the published release and stops if permissions or the
  fan helper wouldn't carry over.
- Releases don't contain the debug hooks. To drive the interface from a script, build with
  `CONFIG=debug ./scripts/build-app.sh` and run with `MANTLE_DEBUG_HOOKS=1`.


`./scripts/release.sh X.Y.Z --publish` sets the version, builds, signs, notarizes, staples, zips, pushes the tag and creates the
GitHub release with `Mantle.zip` and `Mantle.zip.sha256`. Without `--publish` it builds
everything in `build/release/` and prints the commands to publish by hand. It also prints the
version and sha256 for the Homebrew cask template in `packaging/homebrew/mantle.rb`.

## License

MIT, see [`LICENSE`](LICENSE). Mantle is an independent project and isn't affiliated with Apple.

<p align="center"><img src="docs/assets/icon.png" alt="Manty, the Mantle manta" width="72"><br><sub>Made with care by Manty the manta.</sub></p>
