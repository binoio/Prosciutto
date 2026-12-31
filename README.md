# Prosciutto

A unified Gmail client available both as a **native SwiftUI macOS app** (`ProsciuttoApp/`) and as a **self-hosted web app** (`backend/` + `frontend/`).

## Native macOS App (SwiftUI)

Prosciutto for macOS (`ProsciuttoApp/`) is a standalone Swift 6 / SwiftUI app for macOS 14+ that connects directly to the Gmail API v1 and Google People API v1—no local Python server required.

- **Multi-Window Native UX**: 3-column `NavigationSplitView`, double-click messages to open in dedicated windows (`⌘O`), independent Compose / Reply / Reply All / Forward windows (`⌘N`), and multiple main windows (`⇧⌘N`).
- **Unified & Per-Account Mailboxes**: Unified Inbox, Starred, Sent, Drafts, Spam, Trash, All Mail, per-account views, custom account display names, and custom Gmail labels.
- **Privacy & Keychain Security**: Loopback `127.0.0.1` OAuth2 PKCE flow with tokens stored in the macOS Keychain, remote images blocked by default in sandboxed `WKWebView` HTML rendering, and preconfigured bundled Desktop OAuth support.
- **Native macOS Integrations**: Opt-in macOS Contacts (`Contacts.framework`) for To/Cc/Bcc autocomplete and sender name resolution, per-account native notifications, menu bar quick access, optional Status Bar (`⌘/`), and Sparkle automatic updates.
- **Gmail API-Friendly Caching**: Strategic memory + disk TTL caches for mailbox pages and labels plus 60-second mutation tombstones so deleted/trashed messages never reappear.

### macOS Quick Start

```zsh
# Run Swift unit tests locally (ProsciuttoCore + Prosciutto)
zsh ProsciuttoApp/Scripts/test.sh

# Run ProsciuttoCore tests inside the Linux CI container
zsh ProsciuttoApp/Scripts/test.sh --docker

# Build dist/Prosciutto.app (release, Developer ID signed) and open it
zsh ProsciuttoApp/Scripts/run.sh --bundle
```

See [ProsciuttoApp/README.md](ProsciuttoApp/README.md) for full macOS keyboard shortcuts, preconfigured Google OAuth setup (`setup_gcp_oauth.sh`), and notarization instructions.

## Web App Features

- **Multi-Account Support**: Add multiple Google accounts via OAuth2.
- **Unified Inbox**: View an aggregate list of emails from all connected accounts.
- **Individual Inbox View**: View emails for a specific account.
- **Message Detail Panel**: Polished side panel that opens when selecting a message, with support for full HTML rendering and plain text fallbacks.
- **Compose & Send**: Send emails from any of the connected accounts.
- **Autocomplete & Contacts**: Smart recipient auto-completion in the composer, drawing from a 30-day warm-up of your "Sent" folder (Recents) and synced Google Contacts (via the People API). Includes settings to manage or clear this cache.
- **System Statistics**: Monitor your connected accounts, database size, cache usage, and synced contact counts directly from the Advanced settings.
- **Interactive GCP Scripts**: Easy project setup, API management, and deployment.
- **Mock Tests**: Comprehensive test suite with Google API mocks.
- **GitHub Actions**: Continuous integration with automated tests on every push.

## Keyboard Navigation

Prosciutto is designed to be fully navigable via keyboard:

- **Navigation**:
  - `j` / `k` or `ArrowUp` / `ArrowDown`: Move focus between messages, mailboxes, and buttons.
  - `Enter` / `Space`: Activate the currently focused element (open a message, click a button, etc.).
  - `Right Arrow`: Expand a focused unified mailbox in the sidebar.
  - `Left Arrow`: Collapse a focused unified mailbox in the sidebar.
- **Shortcuts**:
  - `c`: **Compose** a new message.
  - `r`: **Refresh** the current mailbox.
  - `b`: **Toggle sidebar** (expand/collapse).
  - `,` (comma): Open **Settings**.
  - `1` - `5`: Quick-jump to common mailboxes (Inbox, Sent, Drafts, Trash, All Mail).
  - `x`: **Select/Deselect** the currently focused message.

## Technical Architecture

- **Backend**: Python 3.11 with [FastAPI](https://fastapi.tiangolo.com/).
  - **Database**: [SQLModel](https://sqlmodel.tiangolo.com/) (SQLAlchemy + Pydantic) with SQLite for local storage of settings, account tokens, and contact caches.
  - **Caching**: [DiskCache](http://www.grantjenks.com/docs/diskcache/) for improved performance when fetching message details.
  - **Google APIs**: Integrated via `google-api-python-client` using the Gmail API (for mail) and the People API (for contacts) with an OAuth2 flow.
- **Frontend**: Vanilla HTML5, CSS3, and JavaScript.
  - **Structure**: Refactored for maintainability with separate `index.html`, `styles/styles.css`, and `js/app.js` files.
  - **UI**: Modern design with responsive sidebar, multi-tab settings modal, and unified mailbox views.
  - **Icons**: [Font Awesome 6](https://fontawesome.com/).
- **CI/CD**: GitHub Actions for automated testing.

## API Endpoints

### Authentication
- `GET /auth/login`: Initiates OAuth2 flow.
- `GET /auth/callback`: Handles Google OAuth2 callback and stores credentials.

### Accounts & Settings
- `GET /accounts`: List all connected accounts.
- `DELETE /accounts/{id}`: Remove a connected account.
- `GET /settings`: Get current app settings (GCP credentials, theme, etc.).
- `POST /settings`: Update app settings.
- `GET /stats`: Retrieve system statistics (database size, cache size, contact counts).

### Gmail Operations
- `GET /unified/messages`: Unified inbox across all accounts.
- `GET /accounts/{id}/messages`: List messages for a specific account.
- `GET /accounts/{id}/messages/{msg_id}`: Get full details of a specific message.
- `GET /accounts/{id}/search`: Search mail within an account.
- `POST /accounts/{id}/send`: Compose and send an email.

### Contacts & Autocomplete
- `GET /autocomplete`: Fetch ranked autocomplete suggestions for the composer (searches Recents and Google Contacts).
- `GET /accounts/{account_id}/sync-contacts`: Trigger a background delta-sync of Google Contacts.
- `POST /contacts/clear`: Clear the local contacts and recents cache, forcing a full re-sync.

## Prerequisites

- Python 3.9+
- Google Cloud SDK (`gcloud`)
- Docker (optional, for containerized deployment)

## Getting Started

### 1. GCP Setup

Use the interactive script to set up your Google Cloud project and enable necessary APIs (Gmail and People APIs):

```bash
./gcp_setup.sh
```

Choose **Option 1** to create a project and enable the APIs. Follow the instructions to create OAuth2 credentials in the Google Cloud Console. Then, use **Option 2** to save your credentials to `.env`.

### 2. Local Setup (Without Docker)

Create a virtual environment and install dependencies:

```bash
python3 -m venv venv
source venv/bin/activate
pip install -r backend/requirements.txt
```

### 3. Running the App

#### Using standard Python:
Start the FastAPI server from the root directory:

```bash
export PYTHONPATH=.
source venv/bin/activate
python3 -m uvicorn backend.main:app --reload
```

#### Using Docker Compose:
The project uses host-mounted volumes for the database to ensure data persists directly on your machine.
```bash
docker-compose up --build
```

Open [http://localhost:8000](http://localhost:8000) in your browser.

### 4. Configuration

1. Go to the **Settings** panel in the web app.
2. Enter your **Google Client ID** and **Google Client Secret** (if using `web` mode).
3. Click **Save Settings**.
4. Click **+ Add Account** to authenticate your Google accounts.

#### App-like (Desktop) Mode (Client ID only)

If you wish to distribute the application without providing a Client Secret (for example, to end users running the stack locally in a container), you can configure it as a **Desktop** application in the Google Cloud Console.

1. In the [GCP Credentials Console](https://console.cloud.google.com/apis/credentials), create a **Desktop App** OAuth 2.0 Client ID.
2. Note your **Client ID** (you will not need a Client Secret for Desktop Apps).
3. In your `.env` file, set:
   ```env
   GOOGLE_CLIENT_ID=your_desktop_client_id.apps.googleusercontent.com
   OAUTH_APP_TYPE=desktop
   ```
4. Restart the app. Prosciutto will now use **PKCE (Proof Key for Code Exchange)** for the OAuth flow, which does not require a client secret.

**Note on Permanent Deletion**: By default, the app requests the `gmail.modify` scope, which allows moving messages to the Trash but does *not* allow permanent deletion (using the "Permanently Delete" action in the Trash/Spam folders). To enable permanent deletion, you must:
1. Create a `.env` file in the project root.
2. Add `ENABLE_DELETION_SCOPE=true` to the `.env` file.
3. Restart the server and re-authenticate your accounts to grant the new `https://mail.google.com/` scope.

## Deployment

To deploy to Google Cloud Run, use the interactive script:

```bash
./gcp_setup.sh
```

Choose **Option 5** for deployment (after running Option 4 to prepare).

## Testing

Run the mock test suite:

```bash
./venv/bin/python3 -m pytest backend/tests/test_main.py
```

## Teardown

To delete the GCP project and all resources:

```bash
./gcp_setup.sh
```

Choose **Option 6**.
