#!/bin/zsh
#
# setup_gcp_oauth.sh: Enable Gmail + People APIs in a GCP project using gcloud,
# import a Google Desktop App OAuth client JSON into ProsciuttoApp/.env.oauth,
# and rebuild dist/Prosciutto.app with Google OAuth preconfigured.
#
# Usage:
#   zsh ProsciuttoApp/Scripts/setup_gcp_oauth.sh --project <project-id> [--json /path/to/client_secret.json] [--dry-run]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_DIR="${REPO_ROOT}/ProsciuttoApp"
OUT_ENV="${APP_DIR}/.env.oauth"

PROJECT_ID=""
CLIENT_JSON=""
DRY_RUN=0

while (( $# > 0 )); do
    case "$1" in
        --project) PROJECT_ID="${2:?missing project id}"; shift 2 ;;
        --json)    CLIENT_JSON="${2:?missing json path}"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        *) echo "usage: $0 --project <gcp-project-id> [--json /path/to/client_secret.json] [--dry-run]" >&2; exit 2 ;;
    esac
done

if [[ -z "$PROJECT_ID" ]]; then
    PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)"
fi
[[ -n "$PROJECT_ID" ]] || { echo "error: pass --project <gcp-project-id>" >&2; exit 1; }

if (( DRY_RUN )); then
    echo "[dry-run] Would enable gmail.googleapis.com and people.googleapis.com on project '${PROJECT_ID}'"
    if [[ -n "$CLIENT_JSON" ]]; then
        echo "[dry-run] Would extract Desktop OAuth credentials from '${CLIENT_JSON}' into '${OUT_ENV}' and rebuild dist/Prosciutto.app"
    else
        echo "[dry-run] Would open https://console.cloud.google.com/apis/credentials?project=${PROJECT_ID}"
    fi
    exit 0
fi

echo "==> Enabling Gmail API and People API on project ${PROJECT_ID}"
gcloud services enable gmail.googleapis.com people.googleapis.com --project="$PROJECT_ID"

if [[ -z "$CLIENT_JSON" ]]; then
    echo ""
    echo "Create (or download) a Desktop app OAuth 2.0 Client ID in Google Cloud Console:"
    echo "  https://console.cloud.google.com/apis/credentials?project=${PROJECT_ID}"
    echo "  1. Click 'Create Credentials' -> 'OAuth client ID'"
    echo "  2. Application type: 'Desktop app' (name: Prosciutto macOS)"
    echo "  3. Download JSON and re-run:"
    echo "     zsh ProsciuttoApp/Scripts/setup_gcp_oauth.sh --project ${PROJECT_ID} --json ~/Downloads/client_secret_....json"
    open "https://console.cloud.google.com/apis/credentials?project=${PROJECT_ID}"
    exit 0
fi

[[ -f "$CLIENT_JSON" ]] || { echo "error: file not found: ${CLIENT_JSON}" >&2; exit 1; }

PARSED=$(/usr/bin/python3 - "$CLIENT_JSON" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
node = data.get("installed") or data.get("web") or data
cid = node.get("client_id", "").strip()
csec = node.get("client_secret", "").strip()
if not cid:
    sys.exit("error: client_id not found in JSON")
print(cid)
print(csec)
PY
)

CLIENT_ID="$(echo "$PARSED" | sed -n '1p')"
CLIENT_SECRET="$(echo "$PARSED" | sed -n '2p')"

umask 077
cat > "$OUT_ENV" <<EOF
GOOGLE_CLIENT_ID=${CLIENT_ID}
GOOGLE_CLIENT_SECRET=${CLIENT_SECRET}
EOF

echo "✓ Saved preconfigured Desktop OAuth credentials to ${OUT_ENV} (gitignored)"
zsh "${APP_DIR}/Scripts/bundle.sh"
echo "✓ Rebuilt dist/Prosciutto.app with Google OAuth preconfigured"
