#!/bin/zsh
#
# run.sh: Launch Prosciutto for development.
#
#   zsh ProsciuttoApp/Scripts/run.sh          # swift run (debug, from the package)
#   zsh ProsciuttoApp/Scripts/run.sh --bundle # build dist/Prosciutto.app and open it
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_DIR="${REPO_ROOT}/ProsciuttoApp"

if [[ "${1:-}" == "--bundle" ]]; then
    zsh "${APP_DIR}/Scripts/bundle.sh" "${@:2}"
    open "${REPO_ROOT}/dist/Prosciutto.app"
    exit 0
fi

cd "$REPO_ROOT"
exec xcrun swift run --package-path "$APP_DIR" Prosciutto
