<p align="center">
  <img src="SuperMinimalTools/Assets.xcassets/AppIcon.appiconset/icon_128.png" width="96" alt="SuperMinimalTools icon">
</p>

<h1 align="center">SuperMinimalTools</h1>

<p align="center">A super-minimal macOS menu bar utility: CPU temperature, network speed, a developer-focused disk cleaner, and a small torrent client. No Electron, no subscriptions, no telemetry — one tiny native app.</p>

<p align="center">
  <img src="docs/menubar.png" width="240" alt="Menu bar readout: CPU temperature, download and upload speed">
</p>

<p align="center">
  <img src="docs/disk-cleaner.png" width="760" alt="Disk Cleaner window with per-item selection">
</p>

## Features

**📊 Menu bar stats** — live in your status bar, updated every 2 seconds:

- **CPU temperature** — the average CPU die temperature read from the SMC (the same source the Stats app uses), with an IOHID fallback.
- **Network speed** — ↓ download (blue) and ↑ upload (red) across your physical interfaces.
- Each metric can be shown or hidden in **Settings…** (⌘, in the dropdown).

**🧹 Disk Cleaner** — built for developers whose 512 GB disk is always at 95%:

- Scans a **curated catalog** of known junk locations: Xcode DerivedData, Device Support, previews & simulator caches, old simulators, Archives, npm/pnpm/Yarn/Bun/SwiftPM/CocoaPods/Gradle/Cargo/Maven/pub (Flutter)/Homebrew caches, app & browser caches, VS Code/Cursor/Slack/Discord caches, AI model caches, Android emulators & system images, iPhone backups, Docker, logs, and Trash.
- **Project folders**: finds `node_modules`, `Pods` and build outputs (Flutter `build`/`.dart_tool`, Rust `target`, Gradle, Next.js `.next`) in `~/Developer`, `~/Projects`, `~/Documents`… — a `build` folder only counts when its project file (`pubspec.yaml`, `build.gradle`…) sits next to it.
- **Personal files**: leftover installers (`.dmg`, `.pkg`, `.xip`, `.ipsw`) and files over 500 MB in Downloads, Desktop, Documents and Movies.
- **Browse Folders**: a disk-usage browser — start anywhere (home, Library, Developer, any folder), see children sorted by size, drill in, tick items across several folders and move them to the Trash in one go. Standard macOS folders (`~/Library`, `~/Documents`, `~/Library/Caches`…), `.ssh`, Keychains and anything outside your home are protected and can only be viewed.
- **Per-item selection**: expand any category and keep exactly what you need (e.g. keep the DerivedData of the project you're working on).
- **Trash-first**: everything is moved to the Trash unless you explicitly choose permanent deletion. External tools (simulators, Homebrew, Docker) are cleaned via their own CLIs (`simctl`, `brew cleanup`, `docker system prune`) — never raw file deletion.
- Risky categories (Archives, ML models, Docker, emulators, backups, `node_modules`, personal files) are marked **caution** and unchecked by default.
- Disabled by default; enabling walks you through granting Full Disk Access.

**☀️ Keep Screen On** — right in the dropdown: type how many minutes (or tick **Forever**) and flip the switch. The display won't sleep while it's on; the dropdown counts down the time left. Quitting the app always lets the Mac sleep again.

**📋 Clipboard History** — off by default; turn it on in **Settings…**:

- Remembers the last 200 pieces of text you copy, with the app they came from.
- Press **⌃⌘V** anywhere (or choose **Clipboard History…**) for a Spotlight-style picker: type to search, ↑/↓ to choose, ↩ to copy it back, then ⌘V to paste. Right-click an item to delete it.
- Text that password managers mark as concealed or transient is never recorded. The history is stored only on your Mac (`~/Library/Application Support/com.boolery.SuperMinimalTools/clipboard-history.json`, readable only by you) and is deleted when you turn the feature off.

**⬇️ Torrents** — off by default; turn it on in **Settings…**:

- Add magnet links, info hashes, links to `.torrent` files, or drop a `.torrent` file on the window. DHT, PEX and µTP are supported.
- The dropdown shows how many torrents are downloading, the speed and the combined progress; click it to open the full window.
- Pause and resume, choose which files to download, limit speeds, and pick the download folder (Downloads by default).
- Seeding stops at a ratio of 1.0 — you give back as much as you took. Change it in the window's options.
- Removing a torrent keeps its files, or moves them to the Trash if you ask. Turning the feature off pauses everything and keeps the list.

**🇻🇳 Vietnamese Typing** — off by default; turn it on in **Settings…**:

- Telex with Unicode output in every app: `aa` â, `aw` ă, `ee` ê, `oo` ô, `ow` ơ, `uw`/`w` ư, `dd` đ, and `s` `f` `r` `x` `j` for the tones (`z` removes it). Tones go where modern spelling puts them (`hoà`, `thuý`), and can be typed at the end of a word (`vieetj` → `việt`).
- Spell-checked: marks are only added while a word can still be Vietnamese, so `string`, `class` or `google` stay as typed.
- Press **⌃⇧** (on their own) to switch between Vietnamese and English. Each app remembers its own mode; the menu bar shows **VI** or **EN**.
- Quit other Vietnamese input apps (PHTV, OpenKey, EVKey…) first, or letters get marked twice.

## Requirements

- macOS 15 (Sequoia) or newer
- CPU temperature requires Apple Silicon (Intel Macs show `--°`; everything else works)

## Install

### Download

Get [SuperMinimalTools.zip](https://github.com/phanvantai/SuperMinimalTools/releases/latest/download/SuperMinimalTools.zip) from the latest release, unzip it and move the app to Applications. Builds are signed and notarized, and update themselves: the app checks GitHub once a day and asks before installing (turn it off with **Check for updates automatically** in Settings, or use **Check Now** there).

### Build from source

```bash
git clone https://github.com/phanvantai/SuperMinimalTools.git
cd SuperMinimalTools
xcodebuild -project SuperMinimalTools.xcodeproj \
           -scheme SuperMinimalTools -configuration Release build
```

Or open `SuperMinimalTools.xcodeproj` in Xcode and press ⌘R.

### First launch

Builds before 0.1.2 weren't notarized, so macOS Gatekeeper may block them: right-click the app → **Open** → **Open**. They also can't update themselves; download the latest release once.

## Permissions & privacy

- **Accessibility** is requested only when you enable Vietnamese Typing — it lets the app read keystrokes and replace a word as you type. Keystrokes are never stored or sent anywhere.
- **Full Disk Access** is requested only when you enable the Disk Cleaner — macOS protects locations like the Trash and browser caches. The scan is read-only; nothing is deleted until you press Clean and confirm.
- **No sandbox**: reading CPU temperature (SMC/IOKit) and cleaning caches outside the app's own container are impossible in a sandboxed app. This is also why the app can't be on the Mac App Store.
- **Torrents**: while the feature is on, the torrent engine connects to trackers and other peers, who can see your IP address, as with any BitTorrent app. It also asks your router to open a port (UPnP/NAT-PMP). The engine doesn't run while the feature is off.
- No analytics, no data collection. Apart from Torrents, the only network request is the update check: it downloads the release feed (`appcast.xml`) from GitHub, sending nothing but the app's name and version (in the User-Agent). Turn it off in Settings.

## How it works

| Feature | Implementation |
|---|---|
| CPU temperature | SMC `Tp*` die-temperature keys via the AppleSMC user client; IOHID thermal sensors as fallback |
| Network speed | `getifaddrs` byte counters over `en*` interfaces, sampled every 2 s |
| Disk scanning | `FileManager` enumeration of a hard-coded catalog, sizes from `totalFileAllocatedSize` |
| Deletion | `FileManager.trashItem` (recoverable) or `removeItem` (opt-in permanent) |
| Clipboard history | `NSPasteboard` change count polled every 0.5 s; ⌃⌘V via Carbon `RegisterEventHotKey` (no Accessibility permission needed) |
| Vietnamese typing | A `CGEvent` tap on its own thread; each word is recomposed from the keys typed so far, and what changed is retyped as backspaces plus Unicode text |
| Torrents | The [Transmission](https://transmissionbt.com) daemon, bundled and run as a separate process, controlled over its JSON-RPC on a password-protected loopback port |
| Updates | [Sparkle](https://sparkle-project.org), EdDSA-signed zips and an appcast attached to each GitHub release (`scripts/release.sh`) |

## License

[MIT](LICENSE)

The app bundles an unmodified `transmission-daemon` 4.1.5, a separate program under the GNU GPL ([license](Vendor/Transmission/Transmission-License.txt), [source](https://github.com/transmission/transmission/releases/download/4.1.5/transmission-4.1.5.tar.xz)). `scripts/build-transmission.sh` rebuilds it from that source.
