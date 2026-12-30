#!/bin/zsh
#
# test.sh: Run ProsciuttoApp's test suites.
#
#   zsh ProsciuttoApp/Scripts/test.sh          # Swift tests on this Mac (core + app)
#   zsh ProsciuttoApp/Scripts/test.sh --docker # core tests in a Linux container (what CI runs)
#   zsh ProsciuttoApp/Scripts/test.sh --all    # both
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_DIR="${REPO_ROOT}/ProsciuttoApp"
MODE="${1:-local}"

run_local() {
    echo "==> swift test (macOS)"
    (cd "$REPO_ROOT" && xcrun swift test --package-path "$APP_DIR")
}

run_docker() {
    echo "==> ProsciuttoCore tests in Docker"
    local compose="docker compose"
    $compose version >/dev/null 2>&1 || compose="docker-compose"
    (cd "$APP_DIR" && $compose run --rm --build core-tests)
}

case "$MODE" in
    local)    run_local ;;
    --docker) run_docker ;;
    --all)    run_local; run_docker ;;
    *) echo "usage: $0 [--docker|--all]" >&2; exit 2 ;;
esac
