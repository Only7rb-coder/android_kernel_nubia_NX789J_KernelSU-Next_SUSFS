#!/usr/bin/env bash
# Host validation and AOSP Android 15 GKI 6.6.56 source sync for Nubia RedMagic 10 Pro (NX789J).
set -euo pipefail

log()      { printf '[%s] %s\n' "$(date -u '+%H:%M:%S UTC')" "$*"; }
log_err()  { printf '[%s] ERROR: %s\n' "$(date -u '+%H:%M:%S UTC')" "$*" >&2; }
trap 'log_err "setup.sh failed at line ${LINENO} (exit $?)"' ERR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_DEVICE="NX789J"
GKI_FAMILY="android15-6.6"

OS_PATCH_LEVEL="2024-11"
STOCK_TAG="android15-6.6-2024-11_r7"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
DEVICE_CHECK="${TARGET_DEVICE}"

usage() {
  cat <<'EOF'
Usage: scripts/setup.sh [options]

Options:
  --device <MODEL>         Target device guard (must be NX789J or NX789S)
  --patch-level <YYYY-MM>  Locked Android 15 6.6 GKI baseline (2024-11 -> exact stock 6.6.56 RMOS 10)
  --stock-tag <tag>        AOSP release tag for common/ (default: android15-6.6-2024-11_r7)
  --work-dir <path>        Workspace directory (default: ./work)
  -h, --help               Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)      DEVICE_CHECK="${2:?--device requires a value}"; shift 2 ;;
    --patch-level) OS_PATCH_LEVEL="${2:?--patch-level requires a value}"; shift 2 ;;
    --stock-tag)   STOCK_TAG="${2:?--stock-tag requires a value}"; shift 2 ;;
    --work-dir)    WORK_DIR="${2:?--work-dir requires a value}"; shift 2 ;;
    -h|--help)     usage; exit 0 ;;
    *)             log_err "Unknown option: $1"; usage; exit 2 ;;
  esac
done

case "$DEVICE_CHECK" in
  NX789J|NX789S) ;;
  *)
    log_err "Incorrect target device '$DEVICE_CHECK'. This repository exclusively targets Nubia RedMagic 10 Pro (NX789J/NX789S, SM8750, ${GKI_FAMILY})."
    exit 1
    ;;
esac

# Strictly enforce locked 2024-11 / 6.6.56 baseline from config/targets.json
RESOLVED_TAG="$(python3 - "$REPO_ROOT/config/targets.json" "$OS_PATCH_LEVEL" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
patch_level = sys.argv[2]
if cfg.get("device", {}).get("model") != "NX789J" or cfg.get("version") != "android15-6.6":
    sys.exit("ERROR: config/targets.json does not match NX789J / android15-6.6")
targets = {t["date"]: t for t in cfg.get("targets", [])}
if patch_level not in targets:
    sys.exit(
        f"ERROR: Refusing unsupported patch level '{patch_level}'. "
        f"This repository is strictly locked to stock 6.6.56 baseline: {sorted(targets)} "
        f"(do NOT flash 6.6.92 or newer quarterlies on stock 6.6.56 vendor_dlkm)."
    )
print(targets[patch_level].get("aosp_tag", ""))
PY
)"

if [ -z "$STOCK_TAG" ] && [ -n "$RESOLVED_TAG" ]; then
  STOCK_TAG="$RESOLVED_TAG"
fi

# Verify required host tools
MISSING_TOOLS=()
for tool in git curl python3 perl awk sed patch make bc zip gzip sha256sum file; do
  command -v "$tool" >/dev/null 2>&1 || MISSING_TOOLS+=("$tool")
done
if [ "${#MISSING_TOOLS[@]}" -gt 0 ]; then
  log_err "Missing required host tool(s): ${MISSING_TOOLS[*]}"
  log_err "Install with: sudo apt-get install -y bc bison build-essential curl file flex git jq libelf-dev libssl-dev lz4 perl python3 zip"
  exit 1
fi

retry() {
  local n=0
  until [ "$n" -ge 5 ]; do
    "$@" && return 0
    n=$((n + 1))
    log "[!] Retry $n/5 failed for: $*" >&2
    sleep 5
  done
  return 1
}

mkdir -p "$WORK_DIR"
WORK_DIR="$(cd "$WORK_DIR" && pwd)"
KERNEL_WS="$WORK_DIR/kernel"
mkdir -p "$KERNEL_WS" "$WORK_DIR/bin"
export PATH="$WORK_DIR/bin:$PATH"

export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-NX789J Kernel Builder}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-builder@users.noreply.github.com}"
export GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-$GIT_AUTHOR_NAME}"
export GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-$GIT_AUTHOR_EMAIL}"
git config --global user.name >/dev/null 2>&1 || git config --global user.name "$GIT_AUTHOR_NAME"
git config --global user.email >/dev/null 2>&1 || git config --global user.email "$GIT_AUTHOR_EMAIL"

if ! command -v repo >/dev/null 2>&1; then
  log "[*] Downloading Google git-repo launcher..."
  retry curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o "$WORK_DIR/bin/repo"
  chmod +x "$WORK_DIR/bin/repo"
fi

FORMATTED_BRANCH="${GKI_FAMILY}-${OS_PATCH_LEVEL}"
log "=================================================================="
log "[*] Target Device : Nubia RedMagic 10 Pro (${DEVICE_CHECK} / SM8750 / sun)"
log "[*] Syncing AOSP  : common-${FORMATTED_BRANCH} (pinned tag ${STOCK_TAG})"
log "=================================================================="
cd "$KERNEL_WS"

export GIT_CONFIG_COUNT=2
export GIT_CONFIG_KEY_0=http.lowSpeedLimit
export GIT_CONFIG_VALUE_0=1024
export GIT_CONFIG_KEY_1=http.lowSpeedTime
export GIT_CONFIG_VALUE_1=60

MAX_RETRIES=5
RETRY_DELAYS=(15 30 60 120 240)
REPO_SYNC_JOBS="${REPO_SYNC_JOBS:-16}"
REPO_CHECKOUT_JOBS="${REPO_CHECKOUT_JOBS:-$(nproc)}"

attempt=1
while [ "$attempt" -le "$MAX_RETRIES" ]; do
  log "[*] Sync attempt $attempt/$MAX_RETRIES..."
  if repo init -u https://android.googlesource.com/kernel/manifest -b "common-${FORMATTED_BRANCH}" --depth=1; then
    DEFAULT_MANIFEST=".repo/manifests/default.xml"
    TAG_FALLBACK=""
    if [ -n "$STOCK_TAG" ]; then
      log "[*] Pinning exact stock AOSP GKI release tag: ${STOCK_TAG}"
      sed -i "/path=\"common\"/ s|revision=\"[^\"]*\"|revision=\"refs/tags/${STOCK_TAG}\"|" "$DEFAULT_MANIFEST"
      TAG_FALLBACK="$STOCK_TAG"
    fi

    SYNC_TAG_FLAGS="--no-tags"
    [ -n "$TAG_FALLBACK" ] && SYNC_TAG_FLAGS=""
    SYNC_START="$(date +%s)"
    if timeout 25m repo sync -c --current-branch --no-clone-bundle $SYNC_TAG_FLAGS \
         --jobs-checkout="$REPO_CHECKOUT_JOBS" -j"$REPO_SYNC_JOBS"; then
      log "[+] AOSP GKI 6.6.56 sync completed in $(( $(date +%s) - SYNC_START ))s"
      break
    fi
  fi
  if [ "$attempt" -lt "$MAX_RETRIES" ]; then
    DELAY="${RETRY_DELAYS[$((attempt - 1))]}"
    log "[!] Sync failed; cleaning workspace and retrying in ${DELAY}s..." >&2
    find "$KERNEL_WS" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    sleep "$DELAY"
  else
    log_err "All $MAX_RETRIES repo sync attempts failed."
    exit 1
  fi
  attempt=$((attempt + 1))
done

unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1

[ -d "$KERNEL_WS/common" ] || { log_err "$KERNEL_WS/common missing after sync"; exit 1; }
log "[+] Setup complete: $KERNEL_WS"
