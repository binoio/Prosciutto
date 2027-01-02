#!/bin/zsh
#
# build.sh: Prompt for Google Desktop OAuth credentials and build dist/Prosciutto.app.
#
# Usage:
#   zsh ProsciuttoApp/Scripts/build.sh [--version x.y.z] [--save | --no-save] [--open] [--dry-run]
#
# Environment variables (optional; used as defaults when prompting):
#   GOOGLE_CLIENT_ID       Google Desktop OAuth 2.0 Client ID
#   GOOGLE_CLIENT_SECRET   Google Desktop OAuth 2.0 Client Secret (optional)
#   APP_VERSION            Override version stamped into Info.plist
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_DIR="${REPO_ROOT}/ProsciuttoApp"
ENV_OAUTH_FILE="${APP_DIR}/.env.oauth"

VERSION_OVERRIDE="${APP_VERSION:-}"
SAVE_MODE="prompt"   # prompt | save | no-save
OPEN_AFTER=0
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: zsh ProsciuttoApp/Scripts/build.sh [options]

Prompts for the Google Desktop OAuth Client ID (and optional Client Secret),
then builds dist/Prosciutto.app via ProsciuttoApp/Scripts/bundle.sh.

Options:
  --version <x.y.z>  Override the app version stamped into Info.plist
  --save             Save entered credentials to ProsciuttoApp/.env.oauth (gitignored)
  --no-save          Do not save credentials to ProsciuttoApp/.env.oauth
  --open             Open dist/Prosciutto.app after building
  --dry-run          Validate inputs and print actions without writing files or building
  -h, --help         Show this help message
EOF
}

while (( $# > 0 )); do
    case "$1" in
        --version)
            [[ $# -ge 2 && -n "${2:-}" ]] || { echo "error: --version requires a value" >&2; exit 2; }
            VERSION_OVERRIDE="$2"
            shift 2
            ;;
        --save)
            SAVE_MODE="save"
            shift
            ;;
        --no-save)
            SAVE_MODE="no-save"
            shift
            ;;
        --open)
            OPEN_AFTER=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

trim() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

validate_oauth_value() {
    local label="$1"
    local val="$2"
    if [[ ! "$val" =~ ^[A-Za-z0-9._:/-]+$ ]]; then
        echo "error: ${label} contains unsupported characters (expected alphanumeric and . _ : / -)" >&2
        exit 1
    fi
}

# Load existing defaults from environment or gitignored env files (without printing secrets).
DEFAULT_CLIENT_ID="${GOOGLE_CLIENT_ID:-}"
DEFAULT_CLIENT_SECRET="${GOOGLE_CLIENT_SECRET:-}"

if [[ -z "$DEFAULT_CLIENT_ID" && -f "$ENV_OAUTH_FILE" ]]; then
    set -a
    source "$ENV_OAUTH_FILE"
    set +a
    DEFAULT_CLIENT_ID="${GOOGLE_CLIENT_ID:-}"
    DEFAULT_CLIENT_SECRET="${GOOGLE_CLIENT_SECRET:-}"
elif [[ -z "$DEFAULT_CLIENT_ID" && -f "${REPO_ROOT}/.env" ]]; then
    set -a
    source "${REPO_ROOT}/.env"
    set +a
    DEFAULT_CLIENT_ID="${GOOGLE_CLIENT_ID:-}"
    DEFAULT_CLIENT_SECRET="${GOOGLE_CLIENT_SECRET:-}"
fi

# Prompt for Desktop OAuth Client ID
if [[ -n "$DEFAULT_CLIENT_ID" ]]; then
    printf "Google Desktop OAuth Client ID [%s]: " "$DEFAULT_CLIENT_ID"
else
    printf "Google Desktop OAuth Client ID: "
fi
IFS= read -r INPUT_CLIENT_ID || INPUT_CLIENT_ID=""
INPUT_CLIENT_ID="$(trim "$INPUT_CLIENT_ID")"
CLIENT_ID="${INPUT_CLIENT_ID:-$DEFAULT_CLIENT_ID}"

if [[ -z "$CLIENT_ID" ]]; then
    echo "error: Google Desktop OAuth Client ID is required." >&2
    exit 1
fi
validate_oauth_value "Google Desktop OAuth Client ID" "$CLIENT_ID"

if [[ "$CLIENT_ID" != *.apps.googleusercontent.com ]]; then
    echo "warning: Client ID does not end with '.apps.googleusercontent.com'; continuing anyway." >&2
fi

# Prompt for optional Desktop OAuth Client Secret (hidden when reading from a TTY)
if [[ -n "$DEFAULT_CLIENT_SECRET" ]]; then
    printf "Google Desktop OAuth Client Secret (optional, Enter to keep existing): "
else
    printf "Google Desktop OAuth Client Secret (optional, recommended for Desktop OAuth): "
fi
if [[ -t 0 ]]; then
    IFS= read -rs INPUT_CLIENT_SECRET || INPUT_CLIENT_SECRET=""
    printf "\n"
else
    IFS= read -r INPUT_CLIENT_SECRET || INPUT_CLIENT_SECRET=""
fi
INPUT_CLIENT_SECRET="$(trim "$INPUT_CLIENT_SECRET")"
CLIENT_SECRET="${INPUT_CLIENT_SECRET:-$DEFAULT_CLIENT_SECRET}"

if [[ -n "$CLIENT_SECRET" ]]; then
    validate_oauth_value "Google Desktop OAuth Client Secret" "$CLIENT_SECRET"
fi

# Decide whether to persist to ProsciuttoApp/.env.oauth
SHOULD_SAVE=0
case "$SAVE_MODE" in
    save)
        SHOULD_SAVE=1
        ;;
    no-save)
        SHOULD_SAVE=0
        ;;
    prompt)
        if [[ -t 0 ]]; then
            printf "Save credentials to ProsciuttoApp/.env.oauth (gitignored) for future builds? [y/N]: "
            IFS= read -r SAVE_REPLY || SAVE_REPLY=""
            if [[ "$SAVE_REPLY" == [yY] || "$SAVE_REPLY" == [yY][eE][sS] ]]; then
                SHOULD_SAVE=1
            fi
        fi
        ;;
esac

SECRET_STATUS="not set"
[[ -n "$CLIENT_SECRET" ]] && SECRET_STATUS="provided"

if (( DRY_RUN )); then
    echo "[dry-run] Client ID: ${CLIENT_ID}"
    echo "[dry-run] Client Secret: ${SECRET_STATUS}"
    if (( SHOULD_SAVE )); then
        echo "[dry-run] Would write credentials to ${ENV_OAUTH_FILE} (mode 0600)"
    else
        echo "[dry-run] Would not modify ${ENV_OAUTH_FILE}"
    fi
    if [[ -n "$VERSION_OVERRIDE" ]]; then
        echo "[dry-run] Would run APP_VERSION=${VERSION_OVERRIDE} zsh ${APP_DIR}/Scripts/bundle.sh"
    else
        echo "[dry-run] Would run zsh ${APP_DIR}/Scripts/bundle.sh"
    fi
    if (( OPEN_AFTER )); then
        echo "[dry-run] Would open ${REPO_ROOT}/dist/Prosciutto.app"
    fi
    exit 0
fi

if (( SHOULD_SAVE )); then
    (
        umask 077
        cat > "$ENV_OAUTH_FILE" <<EOF
GOOGLE_CLIENT_ID=${CLIENT_ID}
GOOGLE_CLIENT_SECRET=${CLIENT_SECRET}
EOF
    )
    echo "✓ Saved Desktop OAuth credentials to ${ENV_OAUTH_FILE} (gitignored)"
fi

if [[ -n "$VERSION_OVERRIDE" ]]; then
    APP_VERSION="$VERSION_OVERRIDE" \
    GOOGLE_CLIENT_ID="$CLIENT_ID" \
    GOOGLE_CLIENT_SECRET="$CLIENT_SECRET" \
        zsh "${APP_DIR}/Scripts/bundle.sh"
else
    GOOGLE_CLIENT_ID="$CLIENT_ID" \
    GOOGLE_CLIENT_SECRET="$CLIENT_SECRET" \
        zsh "${APP_DIR}/Scripts/bundle.sh"
fi

if (( OPEN_AFTER )); then
    open "${REPO_ROOT}/dist/Prosciutto.app"
fi
