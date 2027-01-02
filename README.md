# MultiScreenDock

[![Website](https://img.shields.io/badge/website-multiscreendock.fgomsan.here.now-2563eb)](https://multiscreendock.fgomsan.here.now/)
[![MultiScreenDock Pro v2.1](https://img.shields.io/badge/MultiScreenDock_Pro_v2.1-multiscreendock.com-7c3aed)](https://multiscreendock.com)
[![Release](https://img.shields.io/github/v/release/fgomsan/MultiScreenDock)](https://github.com/fgomsan/MultiScreenDock/releases/latest)
[![Mac App Store](https://img.shields.io/badge/Mac_App_Store-macOS_13%2B-0D96F6?logo=apple&logoColor=white)](https://apps.apple.com/app/multiscreendock/id6837227538)
[![Apple Notarized](https://img.shields.io/badge/Apple-Notarized-34c759?logo=apple&logoColor=white)](https://github.com/fgomsan/MultiScreenDock/actions/workflows/notarize-release.yml)
[![Microsoft Store](https://img.shields.io/badge/Microsoft_Store-Windows_10%2F11-0078D4?logo=microsoft&logoColor=white)](https://apps.microsoft.com/detail/9N08WLJHKWLR)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B%20Universal-blue)](#requirements)
[![Build](https://github.com/fgomsan/MultiScreenDock/actions/workflows/build.yml/badge.svg)](https://github.com/fgomsan/MultiScreenDock/actions/workflows/build.yml)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/fgomsan)

**The macOS Dock only shows on one display.** MultiScreenDock is a native Swift/AppKit menu-bar app that keeps a live copy of that Dock on every connected monitor, including stacked upper displays where the pointer never hits a screen edge and the system Dock cannot appear.

**El Dock de macOS solo aparece en una pantalla.** MultiScreenDock mantiene una copia en vivo en cada monitor, también en pantallas apiladas arriba, donde el Dock del sistema no puede salir. [Guía breve en español](#español).

> **Open-Source Pledge · MultiScreenDock `1.x` stays free & MIT forever.** Nothing in `v1.14.x` moves behind a paywall.
>
> **Need independent per-display Docks?** **[MultiScreenDock Pro v2.1.0 (macOS)](https://multiscreendock.com)** is out now as a separate standalone app: independent Docks per monitor (*Mirror*, *Custom Mirror*, *Independent*), **visible window count pills (`2…9+`)**, local-screen windows first, **Bring/Return (`⇄` / `↩`)** & **Move All Windows with 1-click Undo**, **live RAM & CPU HUD**, opt-in **music controls for 16 players** (Apple Music, Spotify, TIDAL, VLC, IINA, Audirvāna, Roon, Qobuz & more), automatic workstation profiles & Presentation Mode. One-time purchase (**€14.99 / $14.99** launch offer until Jan 13, 2027, then €19.99 / $19.99 · up to 3 Macs · no subscription · Apple notarized · zero telemetry). **Early Mac App Store buyers, Buy Me a Coffee supporters & PR contributors get Pro `v2.x` free** via `support@multiscreendock.com`.
>
> *Compromiso MIT: MultiScreenDock `1.x` sigue gratis y de código abierto para siempre. **[MultiScreenDock Pro v2.1.0](https://multiscreendock.com)** ya está disponible como app independiente de pago único (14,99 € / $14.99 hasta el 13/01/2027, hasta 3 Macs, sin suscripción; gratis para compradores tempranos del Mac App Store y apoyos en Buy Me a Coffee).*

## What's New in v1.14.2

- **Instant Dock Refresh on App Quit (Direct / Homebrew & Mac App Store):** Closing an app from the secondary Dock or externally now updates running dots and icons immediately instead of waiting on delayed termination notifications or polling:
  - Kernel-level `DispatchSource.makeProcessSource(.exit)` watcher (`NOTE_EXIT`, 15 s cleanup timeout) triggered on right-click **Quit**.
  - `NSWorkspace.shared.observe(\.runningApplications, options: [])` KVO paired with runloop-coalesced, zero-debounce refresh on `didTerminateApplicationNotification`.
  - Disables implicit CoreAnimation fade on `dotLayer.isHidden` so the running indicator disappears instantly just like Apple's native Dock.
  - 100 % public AppKit/Dispatch APIs, MIT-licensed, and Mac App Store App Sandbox compatible.

### Previous: v1.14.1

- **Automatic Launch at Login (`SMAppService`) Recovery After macOS Updates (Direct / Homebrew & Mac App Store):** After certain macOS updates, `SMAppService.mainApp` can silently drop an app's Login Item registration even when **Launch at Login** was enabled. MultiScreenDock now records explicit tri-state intent (`.unset` / `.enabled` / `.disabled`), silently runs one background `register()` recovery when macOS resets it to `.notRegistered` (unified with legacy LaunchAgent cleanup), respects explicit **Off** strictly, and shows a single non-spammy guided alert per macOS build in all **8 languages** (`Open Login Items Settings`, `Later`, `Keep Off`) only if manual re-approval is needed.
- **3,446 Automated CI Assertions:** Expanded test coverage for Launch at Login recovery, legacy migration, and single-screen startup handling.

### Previous: v1.14.0

- **Native macOS Opening Bounce Animation ([#16](https://github.com/fgomsan/MultiScreenDock/issues/16) · Direct / Homebrew & Mac App Store):** Clicking any closed application on your extra Docks (or launching it externally while the Dock is visible) now plays an authentic gravity-eased macOS Dock opening bounce across all revealed monitors in millisecond phase lock:
  - **Edge-Aware Physics & Synchronized Badges:** Bounces cleanly away from the active edge (**Bottom** ↑, **Left** →, **Right** ←) with proportional amplitude (`14–24 pt`), keeps notification badges locked to the bouncing icon, dynamically expands zero-jump panel headroom so neither icon apex nor badge ever clips (even alongside 120 Hz hover magnification), and lands smoothly via a `140 ms` gravity settle when the app finishes opening mid-hop — while keeping transparent headroom click-through for adjacent window controls and freezing panel geometry safely during Finder/FolderStack drag sessions.
  - **Appearance Setting in 8 Languages (On by Default):** Toggle **Animate opening applications** anytime from **Preferences (`⌘,`) → Position, Size & Appearance** or the menu bar / right-click settings menu (EN, ES, FR, DE, PT, IT, JA, ZH). Respects macOS **Reduce Motion** (`accessibilityDisplayShouldReduceMotion`) immediately, ignores `⌘`-click *Reveal in Finder* and already-running apps, isolates per-instance PIDs, and enforces a bounded safety cap so no icon can ever bounce indefinitely.
  - **100 % AppKit / CoreAnimation (Direct & Mac App Store):** Uses only public AppKit & QuartzCore APIs with zero extra permissions, working identically in both Direct/Homebrew and sandboxed Mac App Store builds.
- **3,271 Automated CI Assertions & Continuous MAS Verification:** Expanded the automated suite to cover edge-aware bounce physics, multi-monitor `timeOffset` sync, CoreDrag/FolderStack geometry freezing, `40 ms` mid-settle headroom preservation, `14–80 pt` unclipped icon+badge bounds sweep, strict per-PID instance isolation, presentation-layer hit-testing vs. Issue #9 click-through, and all 8 localized checkbox widths, plus added `-DAPP_STORE` compilation & zero-`ScreenCaptureKit` checks to GitHub Actions CI.

### Previous: v1.13.0

- **App-Specific Right-Click Context Menus ([#17](https://github.com/fgomsan/MultiScreenDock/issues/17) · Direct / Homebrew):** Right-clicking any running app on your secondary Docks (with Accessibility granted) now surfaces native Dock-style, app-specific items without ever stalling the UI (`130 ms` monotonic off-main-thread deadline + `150 ms` fail-open watchdog):
  - **Open & Minimized Windows:** Lists the app's open (`✓` active) and minimized (`◆`) windows directly at the top of the menu; click any window to unminimize, raise, and focus it cleanly across monitors and Spaces (works for Finder too).
  - **Curated Creation Actions (`New Window`, `New Incognito / Private Window`, `New Tab`, `New…`):** Automatically extracts safe, non-destructive creation actions with native right-aligned shortcuts (`⌘N`, `⇧⌘N`, `⌘T`) from the app's File menu (or `Shell` on terminal emulators) across English, Spanish, French, German, Portuguese, Italian, Japanese, Chinese, and Turkish — verified for **VS Code, Google Chrome, Sourcetree, Safari, Obsidian, Terminal, Office, ChatGPT, and Claude**.
  - **Open Recent Submenu:** Surfaces recent projects, workspaces, vaults, repositories, and files directly in a nested submenu while stripping destructive history-clearing actions (*Clear Menu*, *Clear Recently Opened*, *Menüyü Boşalt*, *清除選單*, *メニューをクリア*, etc.) across locales and preserving real filesystem paths/documents.
  - **Per-Instance Process Identity & Edge-Aware Anchoring:** Tracks exact running-app PID & launch date so duplicate instances of the same `.app` never cross-bind, validates live AX menu items fail-closed (`CFBoolean` + live title + leaf check) immediately before pressing, and anchors menus cleanly outside Bottom, Left, and Right Docks (LTR & RTL).
- **3,152 Automated CI Assertions:** Added 120+ new assertions covering multilingual File/Shell discovery, VS Code/Chrome/Sourcetree/Safari/Obsidian/Audacity/HandBrake/VLC curation, destructive-action blocking, tri-state `InstanceResolution`, strict `CFBoolean` decoding, and edge/RTL anchor clamping; Mac App Store edition remains cleanly isolated (`#if !APP_STORE`).

### Previous: v1.12.2

- **Single-Window Preview Deduplication & Phantom Sheet Filtering ([#14](https://github.com/fgomsan/MultiScreenDock/issues/14) · Direct / Homebrew):** Eliminates duplicate preview cards on apps whose Accessibility and WindowServer titles diverge (e.g., Apple Mail unread-count suffixes `"Inbox – 4608 messages"` vs. `"Inbox"`, or ChatGPT's generic `"ChatGPT"` vs. conversation titles — preferring the specific document/conversation title), filters verified hidden Electron/SwiftUI off-screen backing clones at identical frames, and stops closed/cached off-screen sheets (e.g., Mail cleanup dialogs, Safari/Obsidian scratch windows) from appearing as extra phantom previews — all under strict mutual-unique-best AX↔CG matching with zero cross-window action mismatches.
- **Real Content Thumbnails for Minimized Windows ([#14](https://github.com/fgomsan/MultiScreenDock/issues/14) · Direct / Homebrew):** Minimized windows (such as Apple Music, Mail, or Outlook) now attempt live `ScreenCaptureKit` capture (`macOS 14+`) with blank/pure-black dummy-frame filtering, plus a PID-scoped, epoch-guarded volatile-RAM last-known thumbnail fallback (`5 min` strict non-rejuvenating TTL, purged immediately on sleep or feature toggle) so minimized windows show their real content instead of only an app logo.
- **3,032 Automated CI Assertions:** Expanded test coverage across Mail/ChatGPT/Electron deduplication, hidden clone detection, mixed Space/minimized competition vetoes, unknown-state AX safeguards, memory-safe `CGContext` pixel analysis, and timestamp-preserving volatile thumbnail caches.

### Previous: v1.12.1

- **Stale / Ghost App Icon Pruning (`Wine`, CLI & Non-AppKit Processes · [#15](https://github.com/fgomsan/MultiScreenDock/issues/15)):** Validates running apps against live macOS kernel process state (`sysctl` `KERN_PROC_PID` + sandbox-safe `kill(pid, 0)` fallback) to prune dead PIDs (`ESRCH`), POSIX zombies (`SZOMB`), and reused PIDs even when LaunchServices retains a stale `NSRunningApplication` entry, and adds lightweight `0.8 s` live running-app reconciliation so `alwaysVisible` Docks immediately clear apps that exit via `SIGKILL` or change activation policy dynamically.
- **Guided & Auto-Activating Accessibility Toggle ([#15](https://github.com/fgomsan/MultiScreenDock/issues/15) · Direct / Homebrew):** Clicking **Show Notification Badges** (or any Accessibility-gated toggle) without Accessibility trust now shows a clear localized dialog (all 8 languages) with a direct **Open Accessibility Settings** button — including guidance to re-toggle after updates — and automatically ticks ON and loads badges within `0.8 s` once granted, without restarting MultiScreenDock.
- **2,994 Automated CI Assertions:** Added full truth-table and live kernel-probe coverage for `ProcessLivenessEvaluator`, `liveRegularAppsSignature`, and all 8-language Accessibility guidance prompts.

### Previous: v1.12.0

- **Opt-In Live Dock Window Previews on Hover ([#14](https://github.com/fgomsan/MultiScreenDock/issues/14) · Direct / Homebrew):** Hover over any running app icon on your extra Docks to preview its open and minimized windows in a sleek frosted glass popover anchored cleanly above (or beside) Bottom, Left, and Right Docks. Click any preview card to raise, unminimize, and focus that exact window across monitors and Spaces, or hover a card to **Close (`×`)** or **Minimize (`−`)** it directly — complete with diagonal safe-corridor pointer tracking, display badges (`Display 1`, `Display 2`…), and horizontal/vertical scrolling when an app has many windows.
- **Zero-Surprise Multi-Tier Privacy (100 % Opt-In, Off by Default):** Enable **Show window previews on hover** in **Preferences (`⌘,`)** or the menu (8 languages). With **Accessibility + Screen Recording** (macOS 14+), MultiScreenDock shows crisp live Retina `ScreenCaptureKit` window thumbnails (`1.5 s` TTL + instant purge on dismiss/sleep). With **Accessibility only** (or on macOS 13), it renders compact title cards with click-to-focus and Close/Minimize controls. Hovering never fires unexpected macOS Screen Recording dialogs (`CGPreflightScreenCaptureAccess`-gated), and `ScreenCaptureKit` is completely excluded from the sandboxed Mac App Store edition (`#if !APP_STORE`).
- **2,945 Automated CI Assertions:** Expanded test suite covering strict mutual-unique-best AX↔CG window pairing (zero cross-window thumbnail/action mismatches), Bottom/Left/Right popover layout & display clamping, trapezoidal pointer corridor, TTL/epoch thumbnail cache invalidation, and Direct vs. Mac App Store gating.

### Previous: v1.11.0

- **Dynamic Pop-Up Folder Resizing in List View ([#12](https://github.com/fgomsan/MultiScreenDock/issues/12) · Direct & Mac App Store):** List Folder Stacks now automatically resize both width and height to fit your folder's items and full filenames using crisp native `24 pt` row density (`16 pt` icons), expanding up to full display `visibleFrame` height and shrinking narrow folders to save horizontal screen space (with automatic width compression on narrow screens to keep open ancestor strips reachable).
- **Spring-Loaded Internal Drag & Drop Within Folder Stacks ([#12](https://github.com/fgomsan/MultiScreenDock/issues/12) · Direct / Homebrew):** Drag files *within* open List/Grid Folder Stacks without the cascade disappearing — pause over any subfolder (`380 ms`) to spring-load it open, move or `⌥`-copy files directly onto any folder row or parent/child card with symlink-safe validation and cross-volume negotiation, or drag outside the stack (`180 ms`) to fade out and drop onto Finder or other apps as usual (internal folder writes are gated off in the read-only Mac App Store sandbox; drag-out remains supported everywhere).
- **Root Folder Hovering & Smoother Dock Dismiss Animation ([#12](https://github.com/fgomsan/MultiScreenDock/issues/12) · Direct & Mac App Store):** Glide across adjacent pinned Dock folders to switch open stacks seamlessly without clicking off, optionally enable **Open folder stacks on hover** in Preferences (`⌘,`) or the Folder Stacks submenu (8 languages, off by default) for zero-click browsing, and enjoy glitch-free Dock conceal/magnification settle animations.
- **2,832 Automated CI Assertions:** Expanded suite covering dynamic width/height sizing, narrow `800 pt` dynamic-width cascades, tiny physical bounds clamping, symlink-identity & spring-load validation, and uniform batch/mixed-volume `NSDragOperation` negotiation.

### Previous: v1.10.0

- **Native Cascading Hover Submenus in Folder Stacks List View ([#12](https://github.com/fgomsan/MultiScreenDock/issues/12) · Direct & Mac App Store):** Hovering any subfolder — including UNIX symlinks and Finder aliases — inside a **List** Folder Stack automatically cascades its contents side-by-side while keeping all parent folders visible, with automatic right↔left edge flipping, zero-overlap native window shadows, diagonal safe-corridor pointer grace, live scroll cleanup, and click/Finder fallback for unreadable folders.

### Previous: v1.9.0

- **Click Frontmost App Icon to Cycle Windows (PR [#13](https://github.com/fgomsan/MultiScreenDock/pull/13) by [@kazuyahongo](https://github.com/kazuyahongo) · Direct / Homebrew):** Clicking the Dock icon of an already-frontmost app cycles focus to its next window (including Finder, minimized windows, and windows on other Spaces); `Shift`-click cycles backwards asynchronously with bounded timeouts (omitted in the sandboxed Mac App Store edition).
- **Symlink & Finder Alias Subfolder Traversal in Folder Stacks ([#12](https://github.com/fgomsan/MultiScreenDock/issues/12) · Direct & Mac App Store):** UNIX symlinks (`ln -s`) and Finder alias files pointing to directories inside pinned Folder Stacks resolve safely (`[.withoutUI, .withoutMounting]`) and expand seamlessly inside **List**, **Grid**, and **Fan** views with anti-loop depth protection.

### Previous: v1.8.0

- **Live Notification Badges on Secondary Docks (#10 · Direct / Homebrew):** Mirrors red unread notification badges (`3`, `12`, `•`, `1.2k`, `99k+`) from macOS's native Dock (`com.apple.dock` `AXStatusLabel`) using public Accessibility APIs only, scaling smoothly at 120 Hz across Bottom, Left, and Right edges (omitted in Mac App Store sandbox).
- **Persistent Menu Bar Icon Hiding (#11 · Direct & Mac App Store):** Stable `autosaveName` (`MultiScreenDockStatusItem`), native `⌘`-drag removal, bidirectional **System Settings → Menu Bar** sync, and a **Show Icon in Menu Bar** toggle in Preferences (`⌘,`) and the Dock right-click menu.

### Previous: v1.7.0

- **Per-Display Dock Position (`Bottom` / `Left` / `Right` / `Global`):** Place the Dock on a different edge on each monitor from **Preferences (`⌘,`) → Active Displays** or the menu-bar **Active Displays** submenu, persisted per hardware UUID (`@slot:1`/`@slot:2` for twin monitors).
- **Tight-When-Idle Dock Panel, Idempotent AX Window Clamping (#9) & Reliable Finder Drag-and-Drop:** Zero overlap with adjacent window Close (`×`) buttons, zero shrinking loops on Chrome/Electron *Fill* windows, reliable Finder drag-and-drop onto Trash/Downloads/apps, and async `AXFullScreen` secondary-display disambiguation.

![MultiScreenDock mostrando el Dock en todos los monitores](docs/demo.gif)

<p align="center">
  <img src="docs/real-setup-5-monitors.jpg" alt="Real 5-monitor stacked macOS desk (2x LG UltraFine upper row + MacBook Pro 16 + 2x ARZOPA lower row)" width="860" />
  <br />
  <em>The 5-display stacked macOS desk MultiScreenDock was built for: 2× LG UltraFine (upper row) above a 16" MacBook Pro flanked by 2× ARZOPA portable displays (lower row).</em>
</p>

## Features

- **Three visibility modes.** Auto-hide (revealed by dwelling at the bottom edge), **Smart auto-hide** (stays visible when the bottom of a display is clear, and automatically hides per-monitor only when a window overlaps the Dock area — using public `CGWindowListCopyWindowInfo` geometry with zero Accessibility or Screen Recording permissions), or always visible. On a display with another monitor directly underneath, the dwell is longer (90 / 150 / 250 ms instead of 40 / 80 / 160 ms) so a fast vertical crossing does not pop the bar. An optional pill marks the bottom center while the bar is hidden.
- **The same items as your Dock.** Finder, pinned apps, running apps that are not pinned (with a dot, brighter for the frontmost app), pinned files and folders, regular and small Dock spacers (`spacer-tile` / `small-spacer-tile`), and the Trash. Icons refresh from that plist, from `NSWorkspace` launch/quit/activate notifications, and from **Sync Dock Icons Now**.
- **Stays out of the system Dock's way.** The primary display is skipped by default. On any display where the system Dock is currently taking bottom space, the extra bar hides while **Avoid overlapping where native Dock is visible** is on.
- **Settings where your hand already is.** Right-click the bar, Control-click it, or open **MultiScreenDock Settings** at the bottom of an icon's menu. The same menu is on the menu-bar icon (`dock.rectangle`, or the title "Dock+" if that symbol is missing). Per-display toggles, icon size (28 / 36 / 44 / 52 pt, scaled down to fit a narrow screen, floor 20 pt or 14 pt in extreme overflow), hover magnification, and launch at login live there.
- **Clicks that match the Dock closely enough to use.** Click launches or activates. Clicking a pinned folder (`Downloads`, `Documents`, etc.) opens a native **Folder Stack** (**Fan**, **Grid**, or **List** matching your macOS Dock setting, with QuickLook thumbnails, subfolder drill-down, and drag-out); Option-click opens the folder in Finder. Command-click reveals an app, file, or folder in Finder. Option-click hides an app when that app is already frontmost. Right-click can open, show in Finder, hide, quit, switch folder stack style, open a Finder window, or empty the Trash (with confirmation). Drop files on an app to open them with it, on a folder to move them into it (or copy on Option-drag / across volumes), or on the Trash to trash them.
- **A panel that does not take focus.** The bar is a non-activating `NSPanel`. Hovering it leaves the current app active. The label glides smoothly above the hovered icon, and hover magnification renders a zero-latency 120 Hz raised-cosine wave across neighboring icons (up to 1.42×) with focal-point locking so the icon under your pointer never drifts sideways.
- **8 languages built in** (English, Español, Français, Deutsch, Português, Italiano, 日本語, and 简体中文), detected automatically from macOS or switched manually at any time from the **Language** submenu.

## Requirements

- macOS 13.0 or later (`LSMinimumSystemVersion` is 13.0; the binary is built `-target arm64-apple-macos13.0` and `x86_64-apple-macos13.0`).
- Apple silicon or Intel. Release and `./build.sh` both produce one universal binary.
- More than one display is the case this is for. With a single display the bar stays off, because **Skip primary display** defaults to on.

Build from source also needs the Xcode Command Line Tools (`xcode-select --install`), which provide `swiftc`, `lipo`, `iconutil`, and `codesign`.

## Install

### Mac App Store

Install directly from the **[Mac App Store](https://apps.apple.com/app/multiscreendock/id6837227538)** (`€4.99 / $3.99` one-time, strict App Sandbox with zero Accessibility or Screen Recording permissions, automatic Apple updates, Family Sharing, and direct support for ongoing development).

### Homebrew (Direct Build · Free & Open Source · MIT)

```bash
brew tap fgomsan/tap
brew install --cask multiscreendock
```

### Download a release

1. Download [`MultiScreenDock-v1.14.1-macOS.zip`](https://github.com/fgomsan/MultiScreenDock/releases/download/v1.14.1/MultiScreenDock-v1.14.1-macOS.zip) from the [latest release](https://github.com/fgomsan/MultiScreenDock/releases/latest).
2. Unzip it, move `MultiScreenDock.app` to `/Applications`, and open it.
3. Official releases (`v1.3.2+`) are signed with an Apple **Developer ID Application** certificate (`G387RJ72S5`) and **notarized by Apple**, so macOS Gatekeeper opens them directly without warnings.

### Build from source

```bash
git clone https://github.com/fgomsan/MultiScreenDock.git
cd MultiScreenDock
./Tests/run_tests.sh
./build.sh
open ./MultiScreenDock.app
```

`./build.sh` writes `./MultiScreenDock.app`, ad-hoc signs it, and does not notarize it. A local build is not quarantined, so Gatekeeper's download check does not apply.

## Usage

MultiScreenDock runs as a menu-bar app (`LSUIElement`). It has no Dock icon and no main window.

The menu-bar icon, a right-click on the bar, or **MultiScreenDock Settings** on an item opens the same menu:

| Setting | What it does | Default |
| --- | --- | --- |
| Auto-hide / always visible | Slide up after a short dwell at the bottom edge, or stay on screen | Auto-hide |
| Bottom-edge indicator | A small pill at the bottom center while the bar is hidden | On |
| Hover reveal sensitivity | Fast, balanced, or relaxed dwell and hide delay | Balanced |
| Skip primary display | Leave the display that hosts the system Dock alone | On |
| Auto-hide Apple's native Dock | Asks System Events to toggle the system Dock's auto-hide | Off |
| Avoid overlapping the native Dock | Hide the extra bar on a display where the native Dock is visible on the active edge | On |
| Allow on full-screen apps | Join full-screen spaces (`fullScreenAuxiliary`) instead of auto-suppressing on fullscreen monitors | Off |
| Smooth hover magnification | Continuous 120 Hz raised-cosine wave across neighboring icons (horizontal & vertical) | On |
| Animate opening applications | Native macOS gravity-eased launch bounce when opening apps (Bottom/Left/Right, phase-synced across monitors, honors Reduce Motion) | On |
| Position on Screen | Global default (Same as macOS Dock, Bottom, Left, or Right), overridable per display in **Active Displays** | Same as macOS Dock (Auto) |
| Appearance | System (Follow macOS Light / Dark), Light Glass, or Dark Glass | System |
| Folder stacks style | Follow macOS Dock (`Fan` / `Grid` / `List`), or override globally | macOS Dock default |
| Show running unpinned apps | Append regular running apps that are not pinned | On |
| Show notification badges (Accessibility) | Mirror red unread notification counts from macOS's Dock onto secondary Docks (Direct / Homebrew build; requires Accessibility) | On (when trusted) |
| Show window previews on hover | Preview a running app's open & minimized windows on Dock hover with live thumbnails (`ScreenCaptureKit`, macOS 14+) or compact title cards, click-to-focus, and Close/Minimize actions (Direct / Homebrew only; opt-in) | Off |
| Show icon in menu bar | Show or hide the menu-bar icon persistently across restarts (also honors `⌘`-drag removal & System Settings → Menu Bar) | On |
| Icon size | 28, 36, 44, or 52 pt | The system Dock's tile size, when that value is between 20 and 80 |
| Active displays | Turn individual screens on/off and set an independent **Global / Bottom / Left / Right** Dock edge per monitor (persisted by hardware UUID + `@slot` disambiguation for twin monitors) | All non-primary screens (Global) |
| Language | Automatic (macOS) or manual override (EN, ES, FR, DE, PT, IT, JA, ZH) | Automatic |
| Launch at Login | Registers with `SMAppService.mainApp` (System Settings → Login Items) | Off |
| Check for Updates | Manual check + subtle menu-bar update indicator & verified 1-click self-update | Automatic (every 24h) |
| Suggest an Improvement | Opens a pre-filled GitHub Issue template from the menu | — |

**Sync Dock Icons Now** (⌘R in the menu) re-reads the Dock plist immediately. Quit is ⌘Q in that menu.

Click behavior:

- **Click** a pinned or running app to launch or activate it. Click Finder to activate Finder, opening a window at your home folder only when Finder has no windows. Click a pinned folder to open its **Folder Stack** (**Fan**, **Grid**, or **List**), or **Option-click** it to open in Finder. Click a file or the Trash to open it.
- **Command-click** an app, file, or folder to reveal it in Finder. Finder and the Trash ignore the modifier and perform their normal click.
- **Option-click** an app that is already frontmost to hide it. Otherwise the click activates the app.
- **Right-click** an item for Open/Show, Show in Finder, Hide, Quit, New Finder Window, or Empty Trash. The Trash's Empty item is enabled only when the Trash is not empty.
- **Drag files** onto an app, a folder, or the Trash. A drop on a folder moves the files into that folder. A drop on the Trash uses `FileManager.trashItem`.

The reveal strip sits on the bottom center of each enabled display. Its width is the wider of 45% of the display and the bar plus 64 pt, and it is never wider than the display minus 24 pt. It is 20 pt tall, or 26 pt when another display sits directly below. Corners outside that strip do not summon the bar. Once visible, the keep-alive zone always forms a strict superset of the reveal strip plus padding around the bar, then waits out a hide delay (0.22 / 0.32 / 0.45 s).

## Permissions

The core Dock bar and the sandboxed Mac App Store edition do **not** request Accessibility or Screen Recording. Auto-hide uses `NSEvent.addGlobalMonitorForEvents` for mouse movement and drags, and the app never monitors keystrokes.

In the **Direct / Homebrew** build, a few optional power features can use additional macOS permissions **only if you explicitly opt in**:

- **Accessibility (optional):** Used by live top menu bar items on extra displays (falls back to active app + live clock without it), live red Dock notification badges (`AXStatusLabel`), click-to-cycle app windows, maximized-window space reservation, and focusing/closing/minimizing individual windows from **Window Previews on Hover**.
- **Screen Recording (optional, macOS 14+, off by default):** Used *only* when you explicitly enable **Show window previews on hover** to render live on-demand `ScreenCaptureKit` window thumbnails (`SCScreenshotManager`). Hovering never prompts for Screen Recording on its own; without it, Window Previews falls back gracefully to compact window title cards. All thumbnails stay strictly in volatile RAM (`1.5 s` live capture cache + `5 min` strict non-rejuvenating last-known fallback for minimized windows, purged immediately on display sleep, feature toggle, or quit) and are never written to disk or sent over the network. `ScreenCaptureKit` is not linked into the Mac App Store binary.
- **Network Access:** Zero ads, zero analytics, and zero usage telemetry. The sandboxed Mac App Store edition makes zero network requests; the Direct / Homebrew build makes a single optional read-only HTTPS request to GitHub Releases (`api.github.com/repos/fgomsan/MultiScreenDock/releases/latest`, sending `User-Agent: MultiScreenDock/<version>`) when update checking is enabled.

macOS asks for **Automation** permission only when a feature sends Apple events:

| Action | Target | If you deny it |
| --- | --- | --- |
| Finder-icon click, and New Finder Window | Finder | A Finder click falls back to launching Finder.app. **New Finder Window** does not open a window. |
| Empty Trash | Finder | The Trash stays as it is. Opening the Trash still works. |
| Auto-hide Apple's native Dock | System Events | Prompts you to either open System Settings → Automation or explicitly confirm restarting the Dock (`defaults write` + `killall Dock`). |

`Info.plist` includes `NSAppleEventsUsageDescription` for that prompt. Reading `~/Library/Preferences/com.apple.dock.plist` uses your own preferences file and does not raise a permission dialog.

**Launch at Login** uses Apple's `SMAppService.mainApp` API (visible in **System Settings → General → Login Items**). Any legacy `~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist` from earlier versions is migrated and cleaned up automatically.

## Uninstall

Turn off **Launch at Login** from the menu (if enabled), quit from **Quit MultiScreenDock**, then delete the app.

```bash
osascript -e 'tell application id "io.github.fgomsan.MultiScreenDock" to quit' || true
rm -rf /Applications/MultiScreenDock.app
rm -f ~/Library/Preferences/io.github.fgomsan.MultiScreenDock.plist
```

**Launch at Login** uses `SMAppService.mainApp`, so macOS automatically cleans up or lets you toggle the entry in **System Settings → General → Login Items**. The preferences file holds the menu settings (mode, sizes, disabled displays).

From Homebrew, once the cask is installed:

```bash
brew uninstall --cask multiscreendock
brew uninstall --cask --zap multiscreendock
```

`uninstall` quits the app and removes its Login Item registration. `--zap` also deletes the preferences plist.

## Limitations

- This is a separate panel, not Apple's Dock process. There is no inline Safari/App Store download progress bar and no web URL tiles (`url-tile`). Native opening bounce animations are supported starting in `v1.14.0` (both Direct/Homebrew and Mac App Store), regular and small Dock spacers (`spacer-tile` and `small-spacer-tile`) are supported starting in `v1.6.0`, and red notification badges are supported starting in `v1.8.0` in the Direct/Homebrew build when Accessibility is granted (not available in the sandboxed Mac App Store edition).
- Dropping files on a folder **moves** them on the same volume (`FileManager.moveItem`) and **copies** them when Option-dragging or dropping across volumes (`FileManager.copyItem`). If a destination name collision or permission error occurs, the source file stays intact and an alert reports which items failed.
- **Upper** / **Lower** in the displays menu and the stacked-display/side-by-side crossing dwell derive from actual display adjacency (`hasAdjacentMonitor`).
- By default, **Allow on full-screen apps** is off and MultiScreenDock automatically suppresses the Dock on any monitor currently showing a fullscreen window. If enabled, it adds `fullScreenAuxiliary` at Dock window level (some exclusive full-screen games may still cover the bar).
- "Sync" follows the Dock plist and `NSWorkspace` notifications. It is not a private Dock API. A plist change is picked up on the next 0.8 second timer tick, or immediately (clearing cached icons) from **Sync Dock Icons Now**.
- While the pointer is moving, auto-hide evaluates at most about 60 times a second. A timer also fires every 0.8 seconds: it reloads icons when the Dock plist or the native Dock's bottom inset changed, and otherwise re-checks the pointer in auto-hide mode.
- Interface strings are included for 8 languages (English, Spanish, French, German, Portuguese, Italian, Japanese, and Simplified Chinese). Other system locales fall back to English unless overridden in the **Language** submenu.

## Roadmap

- ~~`v1.8.0` — Notification badges on secondary Docks ([#10](https://github.com/fgomsan/MultiScreenDock/issues/10)) & persistent menu bar icon hiding ([#11](https://github.com/fgomsan/MultiScreenDock/issues/11))~~ — **Shipped in `v1.8.0`!**
- Suggestions welcome via [GitHub Issues](https://github.com/fgomsan/MultiScreenDock/issues).

## FAQ

**Does it replace the Dock?**
It draws its own bar from the Dock's plist and from running apps. The system Dock keeps running. The primary display is left to the system Dock unless you turn **Skip primary display** off.

**I only have one monitor. Why is there no bar?**
That display is the primary display, and it is skipped by default. Turn **Skip primary display** off (and if Apple's native Dock is visible at the bottom, either auto-hide the native Dock or turn **Avoid overlapping where native Dock is visible** off).

**Is it signed and notarized?**
Yes. Starting with `v1.3.2`, official releases are built in GitHub Actions, signed with Developer ID (`G387RJ72S5`), notarized with Apple's notary service, and stapled. Local `./build.sh` builds remain ad-hoc signed for development.

**Does it need Accessibility or Screen Recording?**
Not for the Docks, and never in the Mac App Store edition. No Accessibility or Screen Recording trust prompt is part of launch. In the Direct / Homebrew build, optional power features — live top-bar app menus, red notification badges, click-to-cycle windows, and **Show window previews on hover** (off by default) — request Accessibility and/or Screen Recording only when you opt in, and fall back gracefully without them. Automation prompts appear only for the Finder and System Events actions in [Permissions](#permissions).

**What happens if I change icon size or pinned apps in System Settings?**
Pinned apps and folders are re-read when `com.apple.dock.plist` changes. The in-app icon size is independent after you pick a size; the first launch copies the system tile size when it falls between 20 and 80 pt.

**Can I put the bar on the left or the right — or on different edges per display?**
Yes! MultiScreenDock follows your native macOS Dock orientation (**Bottom**, **Left**, or **Right**), lets you override it globally under **Position on Screen**, and starting with `v1.7.0` lets you assign an independent edge (**Global**, **Bottom**, **Left**, or **Right**) to each connected monitor in **Preferences → Active Displays** or the menu-bar **Active Displays** submenu.

**Is the Homebrew cask live?**
Yes, via the official tap (`brew tap fgomsan/tap && brew install --cask multiscreendock`). The cask definition is also mirrored in [`packaging/homebrew/multiscreendock.rb`](packaging/homebrew/multiscreendock.rb).

## Español

MultiScreenDock es una app de barra de menús, en Swift/AppKit, sin dependencias. Muestra en cada monitor una barra sincronizada con tu Dock: Finder, apps fijadas, apps abiertas no fijadas (con un punto; más brillante si están delante), archivos y carpetas fijados, y la Papelera. El monitor principal se omite por defecto para no tapar el Dock del sistema.

En pantallas apiladas o contiguas, cuando el borde activo comparte frontera con otro monitor, la barra espera un poco más en ese borde (90, 150 o 250 ms según la sensibilidad) para no abrirse cuando el cursor solo está de paso hacia la otra pantalla.

**Novedades en v1.14.1:**
- **Recuperación automática de *Abrir al iniciar sesión* (`SMAppService`) tras actualizaciones de macOS (Directa/Homebrew y Mac App Store):** Si macOS pierde el registro de inicio de sesión tras una actualización, MultiScreenDock repara el estado automáticamente en segundo plano respetando siempre tu intención explícita (`Activado` / `Desactivado`) y muestra un único aviso guiado por versión de macOS en los **8 idiomas** únicamente si requiere reaprobación manual (**`3.446` aserciones automáticas en CI**).
- **MultiScreenDock Pro v2.0 ya disponible:** Si necesitas Docks independientes por monitor, ventanas locales primero, traer/devolver ventanas desde miniaturas (`⇄`/`↩`), perfiles automáticos y Modo Presentación, visita **[multiscreendock.com](https://multiscreendock.com)** (`14,99 € / $14.99` pago único hasta el `13/01/2027`, hasta 3 Macs; `v1.x` sigue gratis y MIT para siempre; compradores tempranos de MAS y Buy Me a Coffee tienen Pro gratis vía `support@multiscreendock.com`).

**Novedades previas en v1.14.0:**
- **Animación nativa de apertura de aplicaciones ([#16](https://github.com/fgomsan/MultiScreenDock/issues/16) · Directa/Homebrew y Mac App Store):** Al abrir una app cerrada desde tus Docks secundarios (o externamente mientras el Dock está visible), su icono realiza ahora el rebote nativo con curva de gravedad de macOS sincronizado en fase entre todos los monitores visibles, adaptado al borde activo (**Abajo** ↑, **Izquierda** →, **Derecha** ←), con globos de notificación acoplados, aterrizaje suave de `140 ms`, expansión temporal sin recorte ni pérdida de *click-through* y bloqueo seguro de geometría durante arrastres de Finder/FolderStack.
- **Ajuste de Apariencia en los 8 idiomas (activado por defecto):** Activa o desactiva **Animar apertura de aplicaciones** desde **Preferencias (`⌘,`)** o el menú de la barra; respeta al instante **Reducir movimiento** de macOS, aísla instancias por PID y funciona sin permisos adicionales tanto en la edición Directa/Homebrew como en el Mac App Store (**`3.271` aserciones automáticas en CI**).

**Novedades previas en v1.13.0:**
- **Menú de clic derecho específico por app, como el Dock nativo ([#17](https://github.com/fgomsan/MultiScreenDock/issues/17) · Directa/Homebrew):** Al hacer clic derecho sobre cualquier app abierta en tus Docks secundarios (con Accesibilidad concedida) ahora muestra —sin bloquear nunca el hilo principal (`130 ms` monotónicos + watchdog `150 ms`)—:
  - **Ventanas abiertas y minimizadas** (`✓` activa, `◆` minimizada, incluido el Finder) con clic directo para traer al frente o desminimizar entre monitores y Spaces.
  - **Acciones rápidas de creación** (*Nueva ventana*, *Nueva ventana privada/Incógnito*, *Nueva pestaña*, *Nuevo…* con sus atajos `⌘N`/`⇧⌘N`/`⌘T`) leídas del menú *Archivo/File* (o *Shell* en emuladores de terminal) en los 8 idiomas + turco, verificadas para **VS Code, Google Chrome, Sourcetree, Safari, Obsidian, Terminal, Office, ChatGPT y Claude**.
  - **Submenú «Abrir recientes»** con proyectos, repositorios, vaults y archivos recientes, filtrando automáticamente las órdenes de borrado de historial en todos los idiomas y anclando el menú limpiamente fuera de Docks Abajo/Izquierda/Derecha (**`3.152` aserciones automáticas en CI**).

**Novedades previas en v1.12.2:**
- **Eliminación de vistas previas duplicadas y ventanas fantasma ([#14](https://github.com/fgomsan/MultiScreenDock/issues/14) · Directa/Homebrew):** Unifica correctamente apps cuyos títulos difieren entre Accesibilidad y WindowServer (p. ej., sufijos de no leídos en Apple Mail o título genérico en ChatGPT, mostrando el título específico de la conversación), descarta clones ocultos off-screen de Electron/SwiftUI en el mismo frame y filtra paneles cerrados o en caché (Mail, Safari, Obsidian) bajo emparejamiento estricto mutuo AX↔CG.
- **Miniaturas reales de contenido en ventanas minimizadas ([#14](https://github.com/fgomsan/MultiScreenDock/issues/14) · Directa/Homebrew):** Las ventanas minimizadas (como Música, Mail u Outlook) ahora capturan miniatura en vivo vía `ScreenCaptureKit` (`macOS 14+`, filtrando fotogramas vacíos/negros) y utilizan una caché volátil en RAM del último fotograma conocido (aislada por PID, TTL estricto de `5 min`, purgada al reposar o desactivar la opción) en lugar de mostrar solo el icono de la app (**`3.032` aserciones automáticas en CI**).

**Novedades previas en v1.12.1:**
- **Eliminación automática de iconos fantasma (`Wine`, binarios CLI · [#15](https://github.com/fgomsan/MultiScreenDock/issues/15)):** Verifica el estado real en el kernel (`sysctl` `KERN_PROC_PID` + fallback seguro en sandbox) para descartar PIDs muertos, zombies (`SZOMB`) o reutilizados y reconcilia los procesos activos cada `0,8 s` incluso en modo *Siempre visible*.
- **Guía clara y autoactivación de Accesibilidad ([#15](https://github.com/fgomsan/MultiScreenDock/issues/15)):** Al pulsar *Mostrar badges de notificación* sin permiso de Accesibilidad ahora muestra un diálogo claro en los 8 idiomas con botón directo a **Ajustes de Accesibilidad** y activa la casilla automáticamente en cuanto se concede, sin reiniciar la app (**`2.994` aserciones automáticas en CI**).

**Novedades previas en v1.12.0:**
- **Vistas previas de ventanas en vivo al pasar el cursor ([#14](https://github.com/fgomsan/MultiScreenDock/issues/14) · Directa/Homebrew, opt-in):** Pasa el cursor sobre cualquier app abierta en tus Docks secundarios para ver sus ventanas abiertas y minimizadas en un panel traslúcido (compatible con Dock Abajo, Izquierda y Derecha). Haz clic para traer al frente o desminimizar esa ventana exacta entre monitores y Spaces, o usa los botones **Cerrar (`×`)** y **Minimizar (`−`)** al pasar sobre cada tarjeta.
- **Privacidad progresiva sin diálogos sorpresa (desactivado por defecto):** Actívalo desde **Preferencias (`⌘,`)** o el menú (**Mostrar vistas previas de ventanas al pasar el cursor**, 8 idiomas). Con Accesibilidad + Grabación de Pantalla (macOS 14+) muestra miniaturas Retina en vivo vía `ScreenCaptureKit` (purgadas al cerrar/reposar); con solo Accesibilidad (o macOS 13) muestra tarjetas compactas con título, insignia de monitor y botones Cerrar/Minimizar. Excluido por completo del binario sandbox del Mac App Store.
- **2.945 aserciones automáticas en CI** cubriendo emparejamiento estricto mutuo AX↔CG, disposición y límites de pantalla, corredor diagonal del cursor, caché de miniaturas con expiración/época y aislamiento Directa vs. Mac App Store.

**Instalación.** Con Homebrew:

```bash
brew tap fgomsan/tap
brew install --cask multiscreendock
```

O descarga [`MultiScreenDock-v1.14.1-macOS.zip`](https://github.com/fgomsan/MultiScreenDock/releases/download/v1.14.1/MultiScreenDock-v1.14.1-macOS.zip), descomprímela, mueve `MultiScreenDock.app` a `/Applications` y ábrela directamente (firmada con Apple Developer ID y notarizada por Apple, sin avisos de Gatekeeper). Para compilar desde código fuente y ejecutar los tests: `./Tests/run_tests.sh && ./build.sh` en macOS 13 o posterior.

**Permisos y privacidad.** El Dock principal y la edición del Mac App Store no piden Accesibilidad ni Grabación de Pantalla, no hacen conexiones de red y nunca registran pulsaciones de teclado. En la edición Directa/Homebrew, funciones opcionales como los menús en vivo de la barra superior, los globos rojos de notificación, los menús de clic derecho por app o las **Vistas previas de ventanas al pasar el cursor** (desactivadas por defecto) usan Accesibilidad y, solo si activas las miniaturas en vivo en macOS 14+, Grabación de Pantalla (`ScreenCaptureKit`, solo en RAM volátil: caché activa de `1,5 s` y respaldo máximo de `5 min` para ventanas minimizadas, purgadas al reposar, desactivar o salir; nunca en disco ni en red). La única conexión de red opcional en la edición Directa es comprobar si existe una nueva versión en GitHub Releases (`api.github.com`, cero telemetría ni analítica). macOS pedirá permiso de Automatización al controlar el Finder (clic en el icono de Finder, ventana nueva, vaciar la Papelera) o System Events (ocultar automáticamente el Dock del sistema). Si rechazas System Events, ofrece abrir Ajustes del Sistema o confirmar explícitamente el reinicio del Dock.

**Uso.** Clic derecho sobre la barra, o el icono `dock.rectangle` en la barra de menús. Clic abre o activa (y en carpetas fijadas como `Descargas` despliega la **pila nativa** en **Abanico**, **Cuadrícula** o **Lista** con miniaturas QuickLook; ⌥-clic abre la carpeta en el Finder). ⌘-clic muestra el ítem en el Finder (salvo Finder y la Papelera). ⌥-clic oculta la app si ya está delante. Arrastrar archivos a una carpeta los mueve dentro (o los copia con ⌥-arrastrar o entre volúmenes distintos).

**Desinstalar.** Desactiva **Abrir automáticamente al iniciar sesión** en el menú (si estaba activo), sal de la app y borra `MultiScreenDock.app`. Los ajustes están en `~/Library/Preferences/io.github.fgomsan.MultiScreenDock.plist`.

Soporta los bordes inferior, izquierdo y derecho (incluso de forma independiente por pantalla desde `v1.7.0`), globos rojos de notificación en tiempo real (edición Directa/Homebrew desde `v1.8.0`), ocultación persistente del icono de barra de menús, aumento continuo en onda cosenoidal a 120 Hz con bloqueo focal bajo el puntero, apariencia en Cristal claro y oscuro, pilas de carpetas desplegables y selector de idioma en vivo (8 idiomas) en el menú; no reproduce barras de progreso de descarga.

## Support

MultiScreenDock is free and open source. If it makes your multi-monitor workflow better, you can support its development on [Buy Me a Coffee](https://buymeacoffee.com/fgomsan).

## License

[MIT](LICENSE). Copyright (c) 2026 Fernando Gómez Sancha.
