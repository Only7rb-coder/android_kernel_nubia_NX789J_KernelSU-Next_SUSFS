#!/usr/bin/env bash
# Safely clean build outputs (dist/) and optionally the synced AOSP workspace (--all) for NX789J.
set -euo pipefail

log()     { printf '[%s] %s\n' "$(date -u '+%H:%M:%S UTC')" "$*"; }
log_err() { printf '[%s] ERROR: %s\n' "$(date -u '+%H:%M:%S UTC')" "$*" >&2; }

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/dist}"
CLEAN_ALL="false"

usage() {
  cat <<'EOF'
Usage: scripts/clean.sh [options]

Options:
  --work-dir <path>  Workspace directory (default: ./work)
  --out-dir <path>   Output artifacts directory (default: ./dist)
  --all              Also remove the synced AOSP GKI workspace (work/)
  -h, --help         Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --work-dir) WORK_DIR="${2:?--work-dir requires a value}"; shift 2 ;;
    --out-dir)  OUT_DIR="${2:?--out-dir requires a value}"; shift 2 ;;
    --all)      CLEAN_ALL="true"; shift ;;
    -h|--help)  usage; exit 0 ;;
    *)          log_err "Unknown option: $1"; usage; exit 2 ;;
  esac
done

safe_rm_dir() {
  local target="$1" label="$2" resolved
  [ -d "$target" ] || { log "[*] ${label} already clean: $target"; return 0; }
  resolved="$(cd "$target" && pwd)"
  case "$resolved" in
    "/"|"$HOME"|"$REPO_ROOT"|"/tmp"|"/var"|"/usr"|"/etc")
      log_err "Refusing to remove protected path ($label): $resolved"
      exit 1
      ;;
  esac
  log "[*] Removing ${label}: $resolved"
  rm -rf "$resolved"
}

safe_rm_dir "$OUT_DIR" "build output directory"
if [ "$CLEAN_ALL" = "true" ]; then
  safe_rm_dir "$WORK_DIR" "synced workspace directory"
fi

log "[+] Cleanup complete."
