# Prosciutto for macOS

A native SwiftUI macOS client for unified Gmail mailboxes, built to match the architecture and packaging conventions of `atmo` and `overland`.

## Features

- **Pure Native Swift 6 & SwiftUI (macOS 14+)**: Direct Gmail API v1 and Google People API v1 integration—no local Python server required.
- **Unified & Per-Account Mailboxes**: 3-column `NavigationSplitView` with Unified Inbox, Starred, Sent, Drafts, Spam, Trash, All Mail, per-account views, and custom Gmail labels.
- **Secure Google OAuth2 (Loopback PKCE)**: Uses a local ephemeral `127.0.0.1` loopback listener with RFC 7636 PKCE and stores OAuth tokens in the macOS Keychain (`io.bino.prosciutto.oauth`).
- **Rich HTML Rendering & Compose**: Sandboxed `WKWebView` email viewer (optional remote image blocking, links open in your default browser), plus Compose/Reply/Reply All/Forward/Drafts with live contact autocomplete.
- **Menu Bar Extra & Native Notifications**: Quick unread badge, recent unread preview, compose shortcut, and background Gmail History API polling with macOS UserNotifications.
- **Sparkle Updates & Notarization**: Embedded `Sparkle.framework` with `bundle.sh` and `notarize.sh` scripts.

## Prerequisites

- macOS 14+ with Xcode / Swift 6 toolchain
- A Google Cloud OAuth 2.0 **Desktop App** Client ID with the **Gmail API** and **People API** enabled (see the root `gcp_setup.sh` or Google Cloud Console)

## Build, Run & Test

```zsh
# Generate the macOS Tahoe squircle AppIcon.icns
xcrun swift ProsciuttoApp/Scripts/generate_icon.swift

# Run the Swift unit test suite (ProsciuttoCore + Prosciutto)
zsh ProsciuttoApp/Scripts/test.sh

# Run ProsciuttoCore tests inside the Linux CI container
zsh ProsciuttoApp/Scripts/test.sh --docker

# Run in debug mode
zsh ProsciuttoApp/Scripts/run.sh

# Build dist/Prosciutto.app (release) and open it
zsh ProsciuttoApp/Scripts/run.sh --bundle

# Sign and notarize for distribution (supports --dry-run)
zsh ProsciuttoApp/Scripts/notarize.sh --dry-run
```

## Configuration

1. Launch Prosciutto and open **Settings (`⌘,`) → Google OAuth**.
2. Paste your Google **Desktop App Client ID** (Client Secret is optional for Desktop PKCE mode) and click **Save OAuth Settings**.
   - Alternatively, export `GOOGLE_CLIENT_ID` in your environment before launching.
3. Open **Settings → Accounts** (or click **Add Gmail Account** on the welcome screen) to connect one or more Gmail accounts.
