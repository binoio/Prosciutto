# Prosciutto for macOS

A native Swift 6 / SwiftUI macOS 14+ client for unified Gmail mailboxes, built to match the architecture and packaging conventions of `atmo` and `overland`.

## Features

- **Pure Native Swift 6 & SwiftUI (macOS 14+)**: Direct Gmail API v1 and Google People API v1 integration—no local Python server required.
- **Multi-Window Mail & Compose**: 3-column `NavigationSplitView` main windows (`⇧⌘N`), double-click any message (or press `⌘O`) to open it in its own window, and independent Compose / Reply / Reply All / Forward windows with upper-left Send & Save Draft toolbar actions.
- **Unified & Per-Account Mailboxes**: Unified Inbox, Starred, Sent, Drafts, Spam, Trash, All Mail, per-account views, custom account display names, custom Gmail labels, and single-account clutter reduction.
- **Secure Google OAuth2 (Loopback PKCE)**: Uses a POSIX `127.0.0.1` ephemeral-port loopback listener with RFC 7636 PKCE, stores OAuth tokens in the macOS Keychain (`io.bino.prosciutto.oauth`), and supports preconfigured bundled Desktop OAuth credentials without exposing client configuration in Settings.
- **Privacy-First HTML Rendering**: Sandboxed `WKWebView` email viewer with remote images blocked by default (configurable in Settings), external links opening in your default browser, and plain-text fallback.
- **Native macOS Contacts & Autocomplete**: Opt-in `Contacts.framework` integration (with **Grant Access…** in Settings) merged with Google Contacts and Sent-mail recents for To/Cc/Bcc autocomplete and sender name resolution.
- **Strategic Caching & Tombstones**: Memory + disk TTL caches for mailbox folder pages (3 min) and user labels (30 min), immutable message-body caching, and 60-second mutation tombstones preventing deleted/trashed/archived messages from reappearing.
- **Optional Status Bar, Menu Bar & Notifications**: Toggleable bottom Status Bar (`⌘/`, hidden by default), animated **Check Messages** button, per-account macOS notifications, menu bar popover, and a dedicated **Prosciutto → About Prosciutto** window.
- **Sparkle Updates & Notarization**: Embedded `Sparkle.framework` with Atmo-consistent automatic update settings, programmatic macOS Tahoe squircle icon (`AppIcon.icns`), `bundle.sh`, and `notarize.sh`.

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| New Message | `⌘N` |
| New Prosciutto Window | `⇧⌘N` |
| Check Messages | `⇧⌥⌘N` |
| Open Selected Message in New Window | `⌘O` or Double-Click |
| Reply | `⌘R` |
| Reply All | `⇧⌘R` |
| Forward | `⇧⌘F` |
| Archive | `⌘E` |
| Move to Trash | `⌘⌫` |
| Empty Trash… | `⇧⌘⌫` |
| Toggle Mark as Read / Unread | `⇧⌘U` |
| Next / Previous Message | `⌘↓` / `⌘↑` |
| Send Message (in Compose) | `⌘↩` |
| Save Draft (in Compose) | `⌘S` |
| Show / Hide Status Bar | `⌘/` |
| Show Prosciutto Window | `⌘0` |
| Unified Mailboxes (Inbox / Sent / Drafts / Trash / All Mail) | `⌘1` – `⌘5` |
| Settings | `⌘,` |

## Prerequisites

- macOS 14+ with Xcode / Swift 6 toolchain
- A Google Cloud OAuth 2.0 **Desktop App** Client ID with the **Gmail API** and **People API** enabled (see `Scripts/setup_gcp_oauth.sh`)

## Build, Run & Test

```zsh
# Generate the macOS Tahoe squircle AppIcon.icns
xcrun swift ProsciuttoApp/Scripts/generate_icon.swift

# Run the Swift unit test suite on macOS (ProsciuttoCoreTests + ProsciuttoTests)
zsh ProsciuttoApp/Scripts/test.sh

# Run ProsciuttoCoreTests inside the Linux CI container (ubuntu-latest CI target)
zsh ProsciuttoApp/Scripts/test.sh --docker

# Run in debug mode
zsh ProsciuttoApp/Scripts/run.sh

# Build dist/Prosciutto.app (release) and open it
zsh ProsciuttoApp/Scripts/run.sh --bundle

# Prompt for Google Desktop OAuth Client ID (and optional secret) and build dist/Prosciutto.app
zsh ProsciuttoApp/Scripts/build.sh --open

# Sign and notarize for distribution (supports --dry-run)
zsh ProsciuttoApp/Scripts/notarize.sh --dry-run
```

## Preconfigured Desktop OAuth

To build `dist/Prosciutto.app` with Google Desktop OAuth preconfigured (so users launch straight into **Sign in with Google** without seeing OAuth client fields in Settings):

```zsh
# Enable Gmail & People APIs in your GCP project and import the downloaded Desktop OAuth JSON
zsh ProsciuttoApp/Scripts/setup_gcp_oauth.sh \
  --project prosciutto-macos \
  --json ~/Downloads/client_secret_....json
```

This writes credentials to the gitignored `ProsciuttoApp/.env.oauth` (see `ProsciuttoApp/example.env.oauth`) and runs `Scripts/bundle.sh` to embed them into `dist/Prosciutto.app/Contents/Info.plist`.

### Permanently Emptying Trash

By default, Prosciutto requests `gmail.modify` (which allows moving messages to Trash). To enable **File → Empty Trash… (`⇧⌘⌫`)** and sidebar right-click **Empty Trash…**, toggle **Settings → Advanced → Enable Permanently Emptying Trash** and follow the prompt to re-sign in with the `https://mail.google.com/` scope.

## CI

GitHub Actions (`.github/workflows/macos-app.yaml`) runs `ProsciuttoCoreTests` inside a `swift:6.0-noble` Linux container on `ubuntu-latest` (no macOS GitHub runners).
