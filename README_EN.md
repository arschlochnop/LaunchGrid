<div align="center">
  <img src="docs/assets/icon.png" alt="LaunchGrid Icon" width="112" height="112" />

  <h1>LaunchGrid</h1>

  <p>
    <strong>Bring back the classic fullscreen Launchpad experience on macOS 26 (Tahoe)</strong><br />
    Native SwiftUI &amp; AppKit · Instant Pinyin &amp; Fuzzy Search · Drag &amp; Drop Folders · Multi-Display · Zero Dependencies
  </p>

  <p>
    <a href="README.md">简体中文</a> · <strong>English</strong> · <a href="https://github.com/arschlochnop/LaunchGrid/releases/latest">Download Latest</a> · <a href="CHANGELOG.md">Changelog</a>
  </p>

  <p>
    <a href="https://github.com/arschlochnop/LaunchGrid/releases/latest"><img src="https://img.shields.io/github/v/release/arschlochnop/LaunchGrid?style=flat-square&color=2EA44F" alt="Latest Release" /></a>
    <img src="https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple" alt="macOS 26+" />
    <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-1F6FEB?style=flat-square" alt="Universal Binary" />
    <img src="https://img.shields.io/badge/Swift-6%20%7C%20SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
    <img src="https://img.shields.io/badge/Dependencies-Zero-2EA44F?style=flat-square" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" />
  </p>
</div>

---

![LaunchGrid Main Screen with Folder](docs/screenshots/phase2_grid_folder.png)

## Why LaunchGrid?

macOS 26 (Tahoe) removed the classic fullscreen Launchpad grid. **LaunchGrid** is an open-source, native macOS application launcher built from scratch in Swift 6 to bring back the exact muscle memory—fast, minimal, and focused solely on launching apps:

- **Zero Third-Party Dependencies**: Built purely with SwiftUI, AppKit, Carbon HotKey, FSEvents, and `SMAppService` using public macOS APIs.
- **Instant Open (< 20 ms)**: Persistent fullscreen panel + background 2x Retina icon bitmap prewarming keep launch latency around **12–20 ms** and paging smooth even with 200+ apps.
- **Works Over Fullscreen Spaces**: Uses a borderless `.nonactivatingPanel` with `.canJoinAllSpaces` and `.fullScreenAuxiliary` so pressing your hotkey opens right on top of native fullscreen apps without switching Spaces.

---

## Features

- **Automatic App Discovery & Live Refresh**: Scans `/Applications`, `/System/Applications`, and `~/Applications` (including 1st-level subdirectories like `Utilities`), resolves symlinks and aliases, and watches for installs/uninstalls via `FSEvents`.
- **Frosted Glass Fullscreen Grid & Multi-Display**: Automatically opens on the monitor containing your cursor and adapts grid rows/columns to the screen size (or uses your custom fixed dimensions).
- **Trackpad, Mouse Wheel & Keyboard Navigation**:
  - Live finger-tracking horizontal swipe on trackpads with momentum suppression;
  - Dedicated scroll paging engine supporting unphased smooth horizontal wheels (such as **Logitech MX Master 3** thumb wheel, Logi Options+, Mos) as well as stepped mouse wheels;
  - Full keyboard control: type immediately to filter, arrow keys to navigate/page, `Return` to launch, `Esc` to dismiss.
- **Instant Type-to-Search (English + Chinese Pinyin)**: Supports localized names, English bundle names, Chinese characters, full Pinyin (`weixin`), Pinyin initials (`wx`), and syllable prefixes (`qqyy`), with full CJK IME composition safety (`hasMarkedText`).
- **Drag-and-Drop Reordering & Cross-Page Drag**: Reorder apps smoothly, hold near screen edges to flip pages (or drop at the far right of the last page to create a new page), persisted atomically to local JSON.
- **Folders**: Drag one app onto another to create a folder; open in a centered frosted overlay, click the title to rename inline, reorder inside, drag out to return to the grid, and auto-dissolve when emptied.
- **Right-Click Context Menu**: *Reveal in Finder* and *Move to Trash* (confirmed in an in-launcher overlay — Return never deletes, click the button or press `⌘⌫` — with protection for read-only `/System/` apps).
- **Permission-Free Global Hotkey & Settings**: Default `⌥Space` via Carbon `RegisterEventHotKey` (no Accessibility permission needed), customizable shortcut recorder, icon size slider (56–120 pt), custom grid rows/columns, per-app hide/unhide list, layout reset, Dock icon toggle, and Launch at Login (`SMAppService`).

---

## Screenshots

| Fullscreen Grid with Folder Preview | Folder Overlay (Rename / Reorder / Drag Out) |
| :---: | :---: |
| ![Main Grid](docs/screenshots/phase2_grid_folder.png) | ![Folder Overlay](docs/screenshots/phase2_folder_open.png) |

| Instant Pinyin Search (`wx`) | Settings: Appearance & Grid | Settings: Hidden Apps |
| :---: | :---: | :---: |
| ![Search](docs/screenshots/phase1_search.png) | ![Appearance Settings](docs/screenshots/phase2_settings_appearance.png) | ![Hidden Apps](docs/screenshots/phase2_settings_hidden.png) |

---

## Build & Install

### Option 1: Download Prebuilt Universal Binary (Recommended)
1. Download the latest `LaunchGrid-*-macOS-universal.zip` from [GitHub Releases](https://github.com/arschlochnop/LaunchGrid/releases/latest) (Apple Silicon & Intel, ~2.2 MB).
2. Unzip and move `LaunchGrid.app` to `/Applications`.
3. Because the release is ad-hoc signed (not Apple notarized), clear the quarantine flag if macOS Gatekeeper warns on first launch:
   ```bash
   xattr -cr /Applications/LaunchGrid.app
   ```

### Option 2: Build from Source
- **macOS 26+** (Apple Silicon & Intel Universal Binary)
- Xcode 26+ or Swift 6.2+ Command Line Tools

### Build Universal `.app` Bundle (`arm64` + `x86_64`)
```bash
git clone https://github.com/arschlochnop/LaunchGrid.git
cd LaunchGrid

./scripts/bundle.sh --release --universal
```
The bundled app is created at `build/LaunchGrid.app` (with an original CoreGraphics-generated `AppIcon.icns` and ad-hoc code signing). Drag it into `/Applications` to install.

### Run Unit Tests
```bash
./scripts/test.sh
```
Includes **30 Swift Testing unit tests** across 5 suites covering app scanning (symlinks, dual-version Bundle IDs, icon cache invalidation), `FSEvents` directory watching, Pinyin & multi-mode search ranking (including 250-app latency), multi-display layout projection & lossless hide/unhide, folder lifecycle, Trash protection & confirmation key/cancellation policy, and multi-device scroll paging.

---

## Storage & Architecture

Pure domain logic (`Sources/LaunchGridCore`) is strictly separated from UI (`Sources/LaunchGrid`) for testability and performance.

Local plain-text JSON persistence:
- Layout: `~/Library/Application Support/LaunchGrid/layout.json`
- Settings: `~/Library/Application Support/LaunchGrid/settings.json`

## Known Limitations

- Requires **macOS 26+**, non-sandboxed (not distributed via Mac App Store).
- Ad-hoc signed when built locally (not Apple notarized).
- Strictly public APIs only; private-framework 4-finger pinch gesture is intentionally not included.

## License

[MIT License](LICENSE). If LaunchGrid brings back your favorite macOS launcher workflow, consider giving it a **Star**!
