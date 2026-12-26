# Security Policy

## Supported Versions

Only the latest release in the active **MultiScreenDock 1.x** series receives security and macOS compatibility updates.

| Version  | Supported          |
| -------- | ------------------ |
| 1.14.x   | :white_check_mark: |
| < 1.14.0 | :x:                |

## Security & Privacy Architecture

- **Zero Telemetry & Zero Analytics:** MultiScreenDock includes no analytics SDKs, no advertising trackers, no crash-reporting telemetry, and never monitors keystrokes. Your window contents, screenshots, Dock items, and preferences stay strictly on your Mac.
- **Minimal Permissions (Core & Mac App Store):** The core multi-monitor Dock, native opening bounce animations, and the sandboxed **Mac App Store** edition run entirely in user space using standard public `AppKit` / `CoreGraphics` APIs and require **zero** Accessibility or Screen Recording permissions (the Mac App Store binary contains zero `ScreenCaptureKit` linkage or symbols).
- **Opt-In Direct / Homebrew Power Features:** In the unsandboxed Direct / Homebrew edition, optional power features — live secondary top menu bar items, red notification badges (`AXStatusLabel`), app-specific right-click context menus, click-to-cycle windows, maximized-window space reservation, and opt-in **Window Previews on Hover** (off by default) — request **Accessibility** and, only if you explicitly enable live thumbnails on macOS 14+, **Screen Recording** (`ScreenCaptureKit`). Preview thumbnails remain strictly in volatile RAM (`1.5 s` live capture cache + `5 min` strict non-rejuvenating last-known fallback for minimized windows, purged immediately on display sleep, feature disable, or quit) and are never written to disk or transmitted over the network.
- **Strict Network Scope:** The sandboxed Mac App Store and Microsoft Store editions make zero application network requests. The Direct / Homebrew edition makes a single optional read-only HTTPS request to `https://api.github.com/repos/fgomsan/MultiScreenDock/releases/latest` (sending only a standard `MultiScreenDock/<version>` User-Agent) when automatic or manual update checking is enabled. Self-updates enforce HTTPS allowlisting (`github.com` / `*.githubusercontent.com`), zip-slip path validation, designated-requirement `codesign --verify --deep --strict` verification pinned to Team ID `G387RJ72S5`, and Gatekeeper (`spctl`) assessment before replacing the bundle.
- **Code Signing & Notarization:** Official Direct / Homebrew release binaries (`v1.3.2+`) are built in GitHub Actions, signed with an Apple **Developer ID Application** certificate (`G387RJ72S5`) with Hardened Runtime enabled, notarized by Apple, and stapled.

## Reporting a Vulnerability

If you discover a security vulnerability in MultiScreenDock, please report it privately via [GitHub Security Advisories](https://github.com/fgomsan/MultiScreenDock/security/advisories/new) or by opening a minimal issue without exploit details so we can coordinate a fix and release a patched notarized build promptly.
