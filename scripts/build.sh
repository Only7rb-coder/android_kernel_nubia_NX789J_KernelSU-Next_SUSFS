#!/usr/bin/env bash
# Unified Android 15 GKI 6.6.56 build orchestrator for Nubia RedMagic 10 Pro (NX789J / SM8750 / sun / aston).
# Locked strictly to stock RedMagicOS 10 baseline: android15-6.6-2024-11_r7 (exact 6.6.56).
# Works identically for local builds and GitHub Actions CI.
set -euo pipefail

log()     { printf '[%s] %s\n' "$(date -u '+%H:%M:%S UTC')" "$*"; }
log_err() { printf '[%s] ERROR: %s\n' "$(date -u '+%H:%M:%S UTC')" "$*" >&2; }
trap 'log_err "build.sh failed at line ${LINENO} (exit $?)"' ERR

PIPELINE_START="$(date +%s)"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_DEVICE="NX789J"
GKI_FAMILY="android15-6.6"
EXPECTED_KERNEL_VER="6.6.56"

export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-NX789J Kernel CI}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-ci@nx789j-kernel.local}"
export GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-$GIT_AUTHOR_NAME}"
export GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-$GIT_AUTHOR_EMAIL}"
git config --global user.name >/dev/null 2>&1 || git config --global user.name "$GIT_AUTHOR_NAME"
git config --global user.email >/dev/null 2>&1 || git config --global user.email "$GIT_AUTHOR_EMAIL"

# Load audited defaults from config/targets.json (single source of truth)
eval "$(python3 - "$REPO_ROOT/config/targets.json" <<'PY'
import json, shlex, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
pins = cfg["pinned_components"]
kv = {
    "OS_PATCH_LEVEL": cfg.get("default_target", "2024-11"),
    "VARIANT": cfg.get("default_variant", "ksun-susfs"),
    "KSU_COMMIT": pins["ksu"]["commit"],
    "KSU_UAPI_VERSION": pins["ksu"]["default_uapi_version"],
    "SUSFS_COMMIT": pins["susfs"]["commit"],
    "SUSFS_COEXIST_1": pins["susfs"]["coexistence_commits"][0],
    "SUSFS_COEXIST_2": pins["susfs"]["coexistence_commits"][1],
    "NOMOUNT_COMMIT": pins["nomount"]["commit"],
    "BP_PATCHES_COMMIT": pins["bp_patches"]["commit"],
}
for k, v in kv.items():
    print(f"{k}={shlex.quote(str(v))}")
PY
)"

DEVICE_CHECK="NX789J"
STOCK_TAG=""
BRAND_NAME=""
KEEP_KMI="true"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/dist}"
BUILD_BOOT_IMG="true"
CVE_BACKPORTS="true"
SKIP_SYNC="false"

usage() {
  cat <<'EOF'
Usage: scripts/build.sh [options]

Options:
  --device <NX789J|NX789S>         Device guard (rejects non-NX789J targets)
  --patch-level <2024-11>          Locked Android 15 6.6 GKI baseline (2024-11 -> exact stock 6.6.56 RMOS 10)
  --stock-tag <tag>                AOSP release tag for common/ (default: android15-6.6-2024-11_r7)
  --variant <variant>              Build variant (default: ksun-susfs):
                                     ksun-susfs         : RECOMMENDED DAILY DRIVER — KSU-Next + hardened SUSFS v2.4.0 (NoMount OFF)
                                     ksun-only          : MOST STABLE — Pure KSU-Next, zero SUSFS/NoMount VFS hooks
                                     ksun-susfs-nomount : OPTIONAL/EXPERIMENTAL — Adds NoMount Prism VFS + _hook/_pathhide/_ghost
                                     vanilla            : Pure stock AOSP GKI 6.6.56 control build
  --brand <string>                 Optional kernel branding suffix (default: empty = stock KMI)
  --keep-kmi <true|false>          Preserve -android15-<KMI_GEN> when branding (default: true)
  --work-dir <path>                Build workspace directory (default: ./work)
  --out-dir <path>                 Output artifacts directory (default: ./dist)
  --build-boot-img <true|false>    Also pack GKI v4 boot.img alongside AnyKernel3 ZIP (default: true)
  --cve-backports <true|false>     Apply KMI-safe 6.6 CVE backports + s2idle & seq_lseek stability fixes (default: true)
  --ksu-commit <sha|latest>        Pin KernelSU-Next (dev-susfs) commit (default: config/targets.json pin)
  --ksu-uapi-version <N|upstream>  KernelSU-Next UAPI version (default: 5 for Manager v3.4.2; 6, 7, or upstream)
  --susfs-commit <sha|latest>      Pin susfs4ksu (gki-android15-6.6) commit (default: config/targets.json pin)
  --nomount-commit <sha|latest>    Pin NoMount-Suite commit (default: config/targets.json pin)
  --bp-patches-commit <sha|latest> Pin Bouteillepleine/kernel_patches commit (default: config/targets.json pin)
  --skip-sync                      Reuse already-synced kernel workspace
  -h, --help                       Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)            DEVICE_CHECK="${2:?--device requires a value}"; shift 2 ;;
    --patch-level)       OS_PATCH_LEVEL="${2:?--patch-level requires a value}"; shift 2 ;;
    --stock-tag)         STOCK_TAG="${2:?--stock-tag requires a value}"; shift 2 ;;
    --variant)           VARIANT="${2:?--variant requires a value}"; shift 2 ;;
    --brand)             BRAND_NAME="${2?--brand requires a value}"; shift 2 ;;
    --keep-kmi)          KEEP_KMI="${2:?--keep-kmi requires a value}"; shift 2 ;;
    --work-dir)          WORK_DIR="${2:?--work-dir requires a value}"; shift 2 ;;
    --out-dir)           OUT_DIR="${2:?--out-dir requires a value}"; shift 2 ;;
    --build-boot-img)    BUILD_BOOT_IMG="${2:?--build-boot-img requires a value}"; shift 2 ;;
    --cve-backports)     CVE_BACKPORTS="${2:?--cve-backports requires a value}"; shift 2 ;;
    --ksu-commit)        KSU_COMMIT="${2:?--ksu-commit requires a value}"; shift 2 ;;
    --ksu-uapi-version)  KSU_UAPI_VERSION="${2:?--ksu-uapi-version requires a value}"; shift 2 ;;
    --susfs-commit)      SUSFS_COMMIT="${2:?--susfs-commit requires a value}"; shift 2 ;;
    --nomount-commit)    NOMOUNT_COMMIT="${2:?--nomount-commit requires a value}"; shift 2 ;;
    --bp-patches-commit) BP_PATCHES_COMMIT="${2:?--bp-patches-commit requires a value}"; shift 2 ;;
    --skip-sync)         SKIP_SYNC="true"; shift ;;
    -h|--help)           usage; exit 0 ;;
    *)                   log_err "Unknown option: $1"; usage; exit 2 ;;
  esac
done

case "$DEVICE_CHECK" in
  NX789J|NX789S) ;;
  *)
    log_err "Refusing build for '$DEVICE_CHECK'. This tree builds exclusively for Nubia RedMagic 10 Pro (NX789J/NX789S, SM8750, ${GKI_FAMILY})."
    exit 1
    ;;
esac

if [ "$OS_PATCH_LEVEL" != "2024-11" ]; then
  log_err "Refusing --patch-level '${OS_PATCH_LEVEL}'. Baseline is strictly locked to '2024-11' (exact stock 6.6.56 / android15-6.6-2024-11_r7) to match stock NX789J RedMagicOS 10 vendor_dlkm and prevent screen-off/suspend restarts."
  exit 1
fi

case "$VARIANT" in
  ksun-susfs|ksun-only|ksun-susfs-nomount|vanilla) ;;
  *)
    log_err "--variant must be 'ksun-susfs', 'ksun-only', 'ksun-susfs-nomount', or 'vanilla' (got: $VARIANT)"
    exit 2
    ;;
esac

# Resolve target stock tag & AVB OS version from config/targets.json
eval "$(python3 - "$REPO_ROOT/config/targets.json" "$OS_PATCH_LEVEL" <<'PY'
import json, shlex, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
date = sys.argv[2]
tag = ""
os_ver = "15"
stock_uname = ""
stock_scmversion = ""
stock_epoch = ""
stock_timestamp = ""
for t in cfg.get("targets", []):
    if t.get("date") == date:
        tag = t.get("aosp_tag", "")
        os_ver = t.get("os_version", os_ver)
        stock_uname = t.get("stock_uname", "")
        stock_scmversion = t.get("stock_scmversion", "")
        stock_epoch = str(t.get("stock_build_epoch", ""))
        stock_timestamp = t.get("stock_build_timestamp", "")
        break
print(f"DEFAULT_STOCK_TAG={shlex.quote(tag)}")
print(f"OS_VERSION={shlex.quote(os_ver)}")
print(f"STOCK_UNAME={shlex.quote(stock_uname)}")
print(f"STOCK_SCMVERSION={shlex.quote(stock_scmversion)}")
print(f"STOCK_BUILD_EPOCH={shlex.quote(stock_epoch)}")
print(f"STOCK_BUILD_TIMESTAMP={shlex.quote(stock_timestamp)}")
PY
)"
[ -n "$STOCK_TAG" ] || STOCK_TAG="$DEFAULT_STOCK_TAG"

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

mkdir -p "$WORK_DIR" "$OUT_DIR"
WORK_DIR="$(cd "$WORK_DIR" && pwd)"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
KERNEL_WS="$WORK_DIR/kernel"
export PATH="$WORK_DIR/bin:$PATH"

log "=================================================================="
log "[*] NX789J GKI 6.6.56 Stability-First Build Pipeline"
log "[*] Device      : ${DEVICE_CHECK} (SM8750 / sun / aston)"
log "[*] Target      : ${GKI_FAMILY}-${OS_PATCH_LEVEL} (pinned tag ${STOCK_TAG}) / Android ${OS_VERSION}"
log "[*] Variant     : ${VARIANT}"
log "[*] Stability   : CVE backports + s2idle wake fix + seq_lseek guard = ${CVE_BACKPORTS}"
log "=================================================================="

# 1. Static repo validation
bash "$REPO_ROOT/scripts/verify.sh" --static

# 2. Sync AOSP GKI 6.6.56 workspace
if [ "$SKIP_SYNC" != "true" ]; then
  SETUP_ARGS=(--device "$DEVICE_CHECK" --patch-level "$OS_PATCH_LEVEL" --work-dir "$WORK_DIR")
  [ -n "$STOCK_TAG" ] && SETUP_ARGS+=(--stock-tag "$STOCK_TAG")
  bash "$REPO_ROOT/scripts/setup.sh" "${SETUP_ARGS[@]}"
fi

COMMON="$KERNEL_WS/common"
[ -d "$COMMON" ] || { log_err "$COMMON missing"; exit 1; }

# Strictly enforce exact stock 6.6.56 baseline (refuse 6.6.92 or any newer sublevel!)
K_VER="$(awk '/^VERSION =/{print $3; exit}' "$COMMON/Makefile")"
K_PATCH="$(awk '/^PATCHLEVEL =/{print $3; exit}' "$COMMON/Makefile")"
K_SUB="$(awk '/^SUBLEVEL =/{print $3; exit}' "$COMMON/Makefile")"
KERNEL_FULL_VER="${K_VER}.${K_PATCH}.${K_SUB}"
if [ "$KERNEL_FULL_VER" != "$EXPECTED_KERNEL_VER" ]; then
  log_err "Synced kernel version is ${KERNEL_FULL_VER}, expected exact stock baseline ${EXPECTED_KERNEL_VER} (${STOCK_TAG})! Refusing mismatched baseline."
  exit 1
fi

KMI_GEN="$(grep -h '^KMI_GENERATION=' "$COMMON/build.config.common" "$COMMON/build.config.constants" 2>/dev/null | head -n1 | cut -d= -f2 || true)"
KERNEL_SOURCE_COMMIT="$(git -C "$COMMON" rev-parse HEAD 2>/dev/null || echo unknown)"
log "[+] Verified exact stock GKI baseline: ${KERNEL_FULL_VER} (${GKI_FAMILY}, KMI=${KMI_GEN:-unknown}, commit=${KERNEL_SOURCE_COMMIT:0:12})"

# 3. Deterministic build timestamp from AOSP common commit
if [[ "${STOCK_BUILD_EPOCH:-}" =~ ^[0-9]+$ ]] && [ "$STOCK_BUILD_EPOCH" -gt 0 ]; then
  export SOURCE_DATE_EPOCH="$STOCK_BUILD_EPOCH"
else
  COMMIT_EPOCH="$(git -C "$COMMON" log -1 --pretty=%ct 2>/dev/null || true)"
  if [[ "$COMMIT_EPOCH" =~ ^[0-9]+$ ]] && [ "$COMMIT_EPOCH" -gt 0 ]; then
    export SOURCE_DATE_EPOCH="$COMMIT_EPOCH"
  else
    export SOURCE_DATE_EPOCH="$(date -u -d "${OS_PATCH_LEVEL}-05 04:20:00 UTC" +%s)"
  fi
fi
if [ -n "${STOCK_BUILD_TIMESTAMP:-}" ]; then
  export KBUILD_BUILD_TIMESTAMP="$STOCK_BUILD_TIMESTAMP"
else
  export KBUILD_BUILD_TIMESTAMP="$(LC_ALL=C date -u -d "@${SOURCE_DATE_EPOCH}")"
fi
export KBUILD_BUILD_USER="kleaf"
export KBUILD_BUILD_HOST="build-host"
export KBUILD_BUILD_VERSION="1"
export GIT_AUTHOR_DATE="$(date -u -d "@${SOURCE_DATE_EPOCH}" '+%Y-%m-%dT%H:%M:%SZ')"
export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"
log "[*] Stock identity : uname=${STOCK_UNAME:-6.6.56} | date=${KBUILD_BUILD_TIMESTAMP} (epoch=${SOURCE_DATE_EPOCH})"

# 4. Host GLIBC >= 2.38 resolve_btfids fix
GLIBC_VER="$(ldd --version 2>/dev/null | head -n1 | awk '{print $NF}' || echo 0)"
if [ "$(printf '%s\n' "2.38" "$GLIBC_VER" | sort -V | head -n1)" = "2.38" ]; then
  BTF_MK="$COMMON/tools/bpf/resolve_btfids/Makefile"
  if [ -f "$BTF_MK" ] && grep -q '\$(Q)\$(MAKE) -C \$(SUBCMD_SRC) OUTPUT=\$(abspath \$(dir \$@))\/ \$(abspath \$@)' "$BTF_MK"; then
    sed -i '/\$(Q)\$(MAKE) -C \$(SUBCMD_SRC) OUTPUT=\$(abspath \$(dir \$@))\/ \$(abspath \$@)/s//$(Q)$(MAKE) -C $(SUBCMD_SRC) EXTRA_CFLAGS="$(CFLAGS)" OUTPUT=$(abspath $(dir $@))\/ $(abspath $@)/' "$BTF_MK"
    log "[+] Applied GLIBC >= 2.38 EXTRA_CFLAGS fix to resolve_btfids/Makefile"
  fi
fi

# 5. Initialize NX789J Kconfig fragment
FRAG_FILE="$COMMON/nx789j_defconfig.fragment"
: > "$FRAG_FILE"
(
  cd "$COMMON"
  python3 "$REPO_ROOT/patches/append_fragment.py" \
    "$REPO_ROOT/config/nx789j_gki.fragment" \
    --dest "$FRAG_FILE" \
    --label nx789j-gki-base
)

# Metadata placeholders
KSU_VERSION=""
KSU_TAG=""
KSU_RESOLVED_COMMIT=""
KSU_UPSTREAM_BASE=""
SUSFS_VERSION=""
SUSFS_RESOLVED_COMMIT=""
NOMOUNT_VERSION=""
NOMOUNT_RESOLVED_COMMIT=""
BP_PATCHES_RESOLVED_COMMIT=""
APPLIED_CVE_COUNT="0"
SEQ_LSEEK_GUARD="false"
S2IDLE_WAKE_FIX="false"

# Clone pinned Bouteillepleine/kernel_patches (used for CVE backports, s2idle & seq_lseek fixes,
# SUSFS patch reconciler, and optional NoMount + _hook/_pathhide/_ghost cloaks)
BP_PATCHES_DIR="$WORK_DIR/bp_kernel_patches"
rm -rf "$BP_PATCHES_DIR"
retry git clone --depth=10 https://github.com/Bouteillepleine/kernel_patches.git "$BP_PATCHES_DIR"
if [ -n "$BP_PATCHES_COMMIT" ] && [ "$BP_PATCHES_COMMIT" != "latest" ]; then
  if ! git -C "$BP_PATCHES_DIR" cat-file -e "${BP_PATCHES_COMMIT}^{commit}" 2>/dev/null; then
    retry git -C "$BP_PATCHES_DIR" fetch --depth=1 origin "$BP_PATCHES_COMMIT"
  fi
  git -C "$BP_PATCHES_DIR" checkout --detach "$BP_PATCHES_COMMIT"
fi
BP_PATCHES_RESOLVED_COMMIT="$(git -C "$BP_PATCHES_DIR" rev-parse HEAD)"
log "[+] Stability/CVE patches commit: ${BP_PATCHES_RESOLVED_COMMIT:0:12}"

# 6a. Apply KMI-safe 6.6 CVE security backports + s2idle wake storm fix + seq_lseek NULL guard
if [ "$CVE_BACKPORTS" = "true" ]; then
  if [ -d "$BP_PATCHES_DIR/common/cve/6.6" ]; then
    log "[*] Applying 6.6 CVE security backports to $COMMON..."
    CVE_APPLIED=0
    CVE_PRESENT=0
    for cve_patch in "$BP_PATCHES_DIR"/common/cve/6.6/*.patch; do
      [ -f "$cve_patch" ] || continue
      if [ "$(basename "$cve_patch")" = "0913-CVE-2026-74662.patch" ] && \
         [ -f "$BP_PATCHES_DIR/common/cve/6.6/0913-CVE-2026-74662.v2.patch" ]; then
        continue
      fi
      if git -C "$COMMON" apply --check "$cve_patch" 2>/dev/null; then
        git -C "$COMMON" apply "$cve_patch"
        CVE_APPLIED=$((CVE_APPLIED + 1))
        log "  [+] Applied $(basename "$cve_patch")"
      elif git -C "$COMMON" apply --reverse --check "$cve_patch" 2>/dev/null; then
        CVE_PRESENT=$((CVE_PRESENT + 1))
      else
        log "  [!] Skipped $(basename "$cve_patch") (context drift on 6.6.${K_SUB})"
      fi
    done
    APPLIED_CVE_COUNT="$CVE_APPLIED"
    log "[+] CVE backports summary: ${CVE_APPLIED} newly applied, ${CVE_PRESENT} already present in 6.6.${K_SUB}"
  fi

  SEQ_PATCH="$BP_PATCHES_DIR/common/seq_lseek_null_guard.patch"
  if [ -f "$SEQ_PATCH" ]; then
    if git -C "$COMMON" apply --check "$SEQ_PATCH" 2>/dev/null; then
      git -C "$COMMON" apply "$SEQ_PATCH"
      SEQ_LSEEK_GUARD="true"
      log "[+] Applied defensive seq_lseek NULL-deref guard (fs/seq_file.c)"
    elif git -C "$COMMON" apply --reverse --check "$SEQ_PATCH" 2>/dev/null; then
      SEQ_LSEEK_GUARD="true"
      log "[*] seq_lseek NULL-deref guard already present"
    fi
  fi

  S2IDLE_PATCH="$BP_PATCHES_DIR/common/avoid_extra_s2idle_wake_attempts.patch"
  if [ -f "$S2IDLE_PATCH" ]; then
    if git -C "$COMMON" apply --check "$S2IDLE_PATCH" 2>/dev/null; then
      git -C "$COMMON" apply "$S2IDLE_PATCH"
      S2IDLE_WAKE_FIX="true"
      log "[+] Applied PM/s2idle stability fix: avoid_extra_s2idle_wake_attempts.patch (drivers/base/power/wakeup.c)"
    elif git -C "$COMMON" apply --reverse --check "$S2IDLE_PATCH" 2>/dev/null; then
      S2IDLE_WAKE_FIX="true"
      log "[*] avoid_extra_s2idle_wake_attempts.patch already present"
    fi
  fi
fi

# 6b. Integrate KernelSU-Next (+ optional SUSFS v2.4.0 + optional NoMount Prism VFS)
if [ "$VARIANT" = "ksun-only" ] || [ "$VARIANT" = "ksun-susfs" ] || [ "$VARIANT" = "ksun-susfs-nomount" ]; then
  USE_SUSFS="false"
  USE_NOMOUNT="false"
  [ "$VARIANT" = "ksun-susfs" ] && USE_SUSFS="true"
  if [ "$VARIANT" = "ksun-susfs-nomount" ]; then
    USE_SUSFS="true"
    USE_NOMOUNT="true"
  fi

  log "=================================================================="
  if [ "$VARIANT" = "ksun-only" ]; then
    log "[*] Integrating KernelSU-Next ONLY (Most Stable — zero SUSFS/NoMount VFS hooks)"
  elif [ "$USE_NOMOUNT" = "true" ]; then
    log "[*] Integrating KernelSU-Next + Hardened SUSFS v2.4.0 + OPTIONAL NoMount Prism VFS & Cloaks (Experimental)"
  else
    log "[*] Integrating KernelSU-Next + Hardened SUSFS v2.4.0 (RECOMMENDED DAILY DRIVER — NoMount OFF)"
  fi
  log "=================================================================="
  cd "$KERNEL_WS"

  KSUN_DIR="$KERNEL_WS/KernelSU-Next"
  rm -rf "$KSUN_DIR" "$COMMON/drivers/kernelsu"
  retry git clone https://github.com/pershoot/KernelSU-Next.git -b dev-susfs "$KSUN_DIR"
  if [ -n "$KSU_COMMIT" ] && [ "$KSU_COMMIT" != "latest" ]; then
    if ! git -C "$KSUN_DIR" cat-file -e "${KSU_COMMIT}^{commit}" 2>/dev/null; then
      retry git -C "$KSUN_DIR" fetch origin "$KSU_COMMIT"
    fi
    git -C "$KSUN_DIR" checkout --detach "$KSU_COMMIT"
  fi
  KSU_RESOLVED_COMMIT="$(git -C "$KSUN_DIR" rev-parse HEAD)"

  git -C "$KSUN_DIR" fetch --tags origin dev 2>/dev/null || true
  KSU_UPSTREAM_BASE="$(git -C "$KSUN_DIR" merge-base HEAD refs/remotes/origin/dev 2>/dev/null || echo "$KSU_RESOLVED_COMMIT")"
  KSU_COUNT="$(git -C "$KSUN_DIR" rev-list --count "$KSU_UPSTREAM_BASE")"
  KSU_TAG="$(git -C "$KSUN_DIR" describe --tags --abbrev=0 "$KSU_UPSTREAM_BASE" 2>/dev/null || echo "dev")"
  KSU_VERSION="$((30000 + KSU_COUNT))"
  log "[+] KernelSU-Next commit : ${KSU_RESOLVED_COMMIT:0:12} (upstream dev base ${KSU_UPSTREAM_BASE:0:12})"
  log "[+] KernelSU-Next version: ${KSU_VERSION} (tag ${KSU_TAG})"

  # Inject deterministic KSU_GIT_VERSION / KSU_GIT_TAG BEFORE `ifdef KSU_GIT_VERSION_VALID`
  KBUILD="$KSUN_DIR/kernel/Kbuild"
  if [ -f "$KBUILD" ] && ! grep -q '^# NX789J CI: deterministic KSU_VERSION' "$KBUILD"; then
    python3 - "$KBUILD" "$KSU_COUNT" "$KSU_TAG" <<'PY'
import sys
from pathlib import Path

kbuild = Path(sys.argv[1])
ksu_count, ksu_tag = sys.argv[2], sys.argv[3]
src = kbuild.read_text(encoding="utf-8")
block = (
    "# NX789J CI: deterministic KSU_VERSION\n"
    f"KSU_GIT_VERSION := {ksu_count}\n"
    f"KSU_GIT_TAG := {ksu_tag}\n"
    "KSU_GIT_VERSION_VALID := 1\n\n"
)
anchor = "ifdef KSU_GIT_VERSION_VALID\n"
if anchor not in src:
    raise SystemExit("ERROR: ifdef KSU_GIT_VERSION_VALID anchor not found in Kbuild")
kbuild.write_text(src.replace(anchor, block + anchor, 1), encoding="utf-8")
PY
  fi

  # Align KernelSU-Next UAPI version with released Manager APK when requested
  if [ "$KSU_UAPI_VERSION" != "upstream" ] && [[ "$KSU_UAPI_VERSION" =~ ^[0-9]+$ ]]; then
    UAPI_HDR="$KSUN_DIR/uapi/supercall.h"
    DISPATCH_C="$KSUN_DIR/kernel/supercall/dispatch.c"
    if [ -f "$UAPI_HDR" ]; then
      sed -i -E "s|^static const __u32 KERNEL_SU_UAPI_VERSION = [0-9]+;|static const __u32 KERNEL_SU_UAPI_VERSION = ${KSU_UAPI_VERSION};|" "$UAPI_HDR"
      grep -q "KERNEL_SU_UAPI_VERSION = ${KSU_UAPI_VERSION};" "$UAPI_HDR" || {
        log_err "Failed to patch KERNEL_SU_UAPI_VERSION in $UAPI_HDR"
        exit 1
      }
      log "[+] Set KERNEL_SU_UAPI_VERSION = ${KSU_UAPI_VERSION}"
    fi
    if [ "$KSU_UAPI_VERSION" -le 5 ] && [ -f "$DISPATCH_C" ] && grep -q 'KSU_GET_INFO_FLAG_PREINIT' "$DISPATCH_C"; then
      sed -i 's|if (ksu_preinit_enabled_param() && !ksu_late_loaded)|if (KERNEL_SU_UAPI_VERSION >= 6 \&\& ksu_preinit_enabled_param() \&\& !ksu_late_loaded)|' "$DISPATCH_C"
      log "[+] Guarded UAPI v6 PREINIT flag in supercall/dispatch.c for UAPI v${KSU_UAPI_VERSION}"
    fi
  fi

  REL_KSU="$(realpath --relative-to="$COMMON/drivers" "$KSUN_DIR/kernel")"
  ln -sfn "$REL_KSU" "$COMMON/drivers/kernelsu"
  grep -q 'obj-$(CONFIG_KSU) += kernelsu/' "$COMMON/drivers/Makefile" \
    || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$COMMON/drivers/Makefile"
  grep -q 'source "drivers/kernelsu/Kconfig"' "$COMMON/drivers/Kconfig" \
    || sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' "$COMMON/drivers/Kconfig"

  # Stage A (OPTIONAL, only for ksun-susfs-nomount): Apply NoMount Prism VFS + _hook + _pathhide + _ghost BEFORE SUSFS
  if [ "$USE_NOMOUNT" = "true" ]; then
    NOMOUNT_DIR="$WORK_DIR/NoMount-Suite"
    rm -rf "$NOMOUNT_DIR"
    retry git clone --depth=10 https://github.com/Bouteillepleine/NoMount-Suite.git "$NOMOUNT_DIR"
    if [ -n "$NOMOUNT_COMMIT" ] && [ "$NOMOUNT_COMMIT" != "latest" ]; then
      if ! git -C "$NOMOUNT_DIR" cat-file -e "${NOMOUNT_COMMIT}^{commit}" 2>/dev/null; then
        retry git -C "$NOMOUNT_DIR" fetch --depth=1 origin "$NOMOUNT_COMMIT"
      fi
      git -C "$NOMOUNT_DIR" checkout --detach "$NOMOUNT_COMMIT"
    fi
    NOMOUNT_RESOLVED_COMMIT="$(git -C "$NOMOUNT_DIR" rev-parse HEAD)"
    NOMOUNT_VERSION="$(grep -E '^#define NM_MODULE_VERSION' "$NOMOUNT_DIR/hookless/src/nomount.h" | awk '{print $3}' | tr -d '"')"
    log "[+] NoMount-Suite commit : ${NOMOUNT_RESOLVED_COMMIT:0:12} (engine v${NOMOUNT_VERSION})"

    python3 - "$BP_PATCHES_DIR/scripts/apply_nomount_stack.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
if "NOMOUNT_SUITE_FOLDER" in s:
    print("[*] apply_nomount_stack.sh already supports NOMOUNT_SUITE_FOLDER")
    raise SystemExit(0)

modern = '    if [[ "${NOMOUNT_REF:-}" =~ ^[0-9a-f]{40}$ ]]; then'
legacy = '    git clone --depth 1 -b "${NOMOUNT_REF:-main}" https://github.com/Bouteillepleine/NoMount-Suite.git "$NM_SRC" \\'
if modern in s:
    repl = (
        '    if [ -n "${NOMOUNT_SUITE_FOLDER:-}" ] && [ -d "$NOMOUNT_SUITE_FOLDER" ]; then\n'
        '        cp -a "$NOMOUNT_SUITE_FOLDER" "$NM_SRC"\n'
        '    elif [[ "${NOMOUNT_REF:-}" =~ ^[0-9a-f]{40}$ ]]; then'
    )
    open(p, "w", encoding="utf-8").write(s.replace(modern, repl, 1))
    print("[+] Enabled local pinned NOMOUNT_SUITE_FOLDER fast-path in apply_nomount_stack.sh")
elif legacy in s:
    repl = (
        '    if [ -n "${NOMOUNT_SUITE_FOLDER:-}" ] && [ -d "$NOMOUNT_SUITE_FOLDER" ]; then '
        'cp -a "$NOMOUNT_SUITE_FOLDER" "$NM_SRC"; else '
        'git clone --depth 1 -b "${NOMOUNT_REF:-main}" https://github.com/Bouteillepleine/NoMount-Suite.git "$NM_SRC"; fi \\'
    )
    open(p, "w", encoding="utf-8").write(s.replace(legacy, repl, 1))
    print("[+] Enabled local pinned NOMOUNT_SUITE_FOLDER fast-path in apply_nomount_stack.sh (legacy layout)")
PY

    export GITHUB_WORKSPACE="$KERNEL_WS"
    export NOMOUNT_SUITE_FOLDER="$NOMOUNT_DIR"
    export NOMOUNT_REF="$NOMOUNT_RESOLVED_COMMIT"
    export BOUTEILLE_KERNEL_PATCHES_FOLDER="$BP_PATCHES_DIR"
    export COMMON_KERNEL_FOLDER="$COMMON"
    export KSU_FOLDER="$KSUN_DIR"
    export KERNEL_VER="${K_VER}.${K_PATCH}"
    export SUSFS_ON="true"
    export NOMOUNT_ON="true"
    export HOOK_ON="true"
    export PATHHIDE_ON="true"
    export GHOST_ON="true"

    bash "$BP_PATCHES_DIR/scripts/apply_nomount_stack.sh" all
    cmp -s "$NOMOUNT_DIR/hookless/src/nomount.c" "$COMMON/fs/nomount.c" || {
      log_err "Compiled fs/nomount.c does not match pinned NoMount commit $NOMOUNT_RESOLVED_COMMIT!"
      exit 1
    }
    log "[+] Verified fs/nomount.c matches pinned NoMount-Suite @ ${NOMOUNT_RESOLVED_COMMIT:0:12}"
  fi

  # Stage B (ksun-susfs & ksun-susfs-nomount): Integrate SUSFS v2.4.0 + pershoot coexistence
  if [ "$USE_SUSFS" = "true" ]; then
    SUSFS_DIR="$WORK_DIR/susfs4ksu"
    rm -rf "$SUSFS_DIR"
    retry git clone --depth=10 -b "gki-${GKI_FAMILY}" https://gitlab.com/simonpunk/susfs4ksu.git "$SUSFS_DIR"
    if [ -n "$SUSFS_COMMIT" ] && [ "$SUSFS_COMMIT" != "latest" ]; then
      if ! git -C "$SUSFS_DIR" cat-file -e "${SUSFS_COMMIT}^{commit}" 2>/dev/null; then
        retry git -C "$SUSFS_DIR" fetch --depth=1 origin "$SUSFS_COMMIT"
      fi
      git -C "$SUSFS_DIR" checkout --detach "$SUSFS_COMMIT"
    fi
    SUSFS_RESOLVED_COMMIT="$(git -C "$SUSFS_DIR" rev-parse HEAD)"

    retry git -C "$SUSFS_DIR" fetch --depth=2 https://gitlab.com/pershoot/susfs4ksu.git \
      "$SUSFS_COEXIST_1" "$SUSFS_COEXIST_2"
    git -C "$SUSFS_DIR" cherry-pick "$SUSFS_COEXIST_1"
    git -C "$SUSFS_DIR" cherry-pick "$SUSFS_COEXIST_2"

    SUSFS_VERSION="$(grep -E '^#define SUSFS_VERSION' "$SUSFS_DIR/kernel_patches/include/linux/susfs.h" | awk '{print $3}' | tr -d '"')"
    log "[+] SUSFS commit : ${SUSFS_RESOLVED_COMMIT:0:12} (version ${SUSFS_VERSION})"

    cd "$COMMON"

    # Sublevel-specific Android 15 6.6.56 SUSFS context adaptations
    if [ "$K_SUB" -le 92 ]; then
      if ! grep -q '#include <linux/dma-buf.h>' fs/proc/base.c; then
        sed -i '/^#include <linux\/cpufreq_times.h>$/a #include <linux/dma-buf.h>' fs/proc/base.c
        log "[+] Added dma-buf.h context include in fs/proc/base.c (6.6.${K_SUB})"
      fi
    fi
    if [ "$K_SUB" -le 57 ]; then
      if ! grep -q '#include <linux/zswap.h>' mm/memory.c; then
        sed -i '/^#include <linux\/sched\/sysctl.h>$/a #include <linux/zswap.h>' mm/memory.c
        log "[+] Added zswap.h context include in mm/memory.c (6.6.${K_SUB})"
      fi
    fi

    python3 "$REPO_ROOT/patches/susfs_restore_context.py" \
      "$SUSFS_DIR/kernel_patches/50_add_susfs_in_gki-${GKI_FAMILY}.patch" "$COMMON"
    export COMMON_KERNEL_FOLDER="$COMMON"
    export KSU_FOLDER="$KSUN_DIR"
    export SUSFS_FOLDER="$SUSFS_DIR"
    export SUSFS_PATCHES_FOLDER="$SUSFS_DIR/kernel_patches"
    export ANDROID_VER="${GKI_FAMILY%%-*}"
    export KERNEL_VER="${K_VER}.${K_PATCH}"
    export SUSFS_KERNEL_BRANCH="gki-${GKI_FAMILY}"
    bash "$BP_PATCHES_DIR/scripts/apply_susfs_kernel.sh" all

    python3 "$REPO_ROOT/patches/susfs_guard_priority_helpers.py" fs/susfs.c
    python3 "$REPO_ROOT/patches/susfs_fdinfo_fanotify_arity.py" "$COMMON"
  fi

  # Stage C: Universal KernelSU-Next & SUSFS Phase 2 stability/memory/VFS/suspend hardening
  cd "$COMMON"
  python3 "$REPO_ROOT/patches/fix_selinux_hide.py" "$KERNEL_WS"
  python3 "$REPO_ROOT/patches/harden_kernel.py" "$COMMON" "$KSUN_DIR"

  if [ "$USE_NOMOUNT" = "true" ]; then
    bash "$BP_PATCHES_DIR/scripts/apply_nomount_stack.sh" seqno
    if [ -f "$COMMON/.nomount_statfs_state" ] && [ "$(cat "$COMMON/.nomount_statfs_state")" = "deferred" ]; then
      patch -p1 --fuzz=0 -d "$COMMON" < "$BP_PATCHES_DIR/common/_ghost/ghost_statfs_susfs.patch"
      printf 'applied\n' > "$COMMON/.nomount_statfs_state"
      log "[+] Applied deferred _ghost/ghost_statfs_susfs.patch cleanly post-SUSFS"
    fi
    # Keep synthetic setprocattr credential timing equalisation scoped strictly to _hook/NoMount builds
    python3 "$REPO_ROOT/patches/equalise_setprocattr_pershoot.py" "$KSUN_DIR" "$COMMON"
    printf 'decided\n' > "$COMMON/.nomount_setprocattr_state"
  fi

  if [ "$USE_SUSFS" = "true" ]; then
    python3 "$REPO_ROOT/patches/hide_nomount_kallsyms.py" "$COMMON"
    if grep -q 'VMA_PAD_START(' fs/proc/task_mmu.c && ! grep -qE '#include <linux/pgsize_migration(_inline)?\.h>|define VMA_PAD_START' fs/proc/task_mmu.c; then
      sed -i '1a #ifndef VMA_PAD_START\n#define VMA_PAD_START(vma) ((vma)->vm_end)\n#endif' fs/proc/task_mmu.c
      log "[+] Added VMA_PAD_START fallback in fs/proc/task_mmu.c"
    fi
    rm -f "$COMMON/50_add_susfs_in_gki-${GKI_FAMILY}.patch"
  fi

  if [ "$USE_NOMOUNT" = "true" ]; then
    bash "$BP_PATCHES_DIR/scripts/apply_nomount_stack.sh" verify
    rm -f "$COMMON/.nomount_seqno_state" "$COMMON/.nomount_setprocattr_state" "$COMMON/.nomount_statfs_state"
    git -C "$COMMON" checkout -- arch/arm64/configs/gki_defconfig
  fi

  REJ_FILES="$(find "$COMMON" "$KSUN_DIR" -name '*.rej' 2>/dev/null || true)"
  if [ -n "$REJ_FILES" ]; then
    log_err "Patch rejects detected:"
    echo "$REJ_FILES" >&2
    exit 1
  fi

  if [ "$VARIANT" = "ksun-only" ]; then
    python3 "$REPO_ROOT/patches/append_fragment.py" \
      "$REPO_ROOT/config/ksun_only.fragment" \
      --dest "$FRAG_FILE" \
      --label ksun-only
  else
    python3 "$REPO_ROOT/patches/append_fragment.py" \
      "$REPO_ROOT/config/ksun_susfs.fragment" \
      --dest "$FRAG_FILE" \
      --label ksun-susfs
    if [ "$USE_NOMOUNT" = "true" ]; then
      python3 "$REPO_ROOT/patches/append_fragment.py" \
        "$REPO_ROOT/config/nomount.fragment" \
        --dest "$FRAG_FILE" \
        --label nomount
    fi
  fi
fi

(
  cd "$COMMON"
  python3 "$REPO_ROOT/patches/append_fragment.py" --prune --dest "$FRAG_FILE"
)

# 7. Optional kernel branding
if [ -n "$BRAND_NAME" ]; then
  cd "$COMMON"
  if [ "$KEEP_KMI" = "true" ] && [ -n "$KMI_GEN" ]; then
    if grep -q 'scm_version}"' scripts/setlocalversion; then
      sed -i '$d' scripts/setlocalversion
      echo "echo \"${K_VER}.${K_PATCH}.${K_SUB}-android15-${KMI_GEN}-${BRAND_NAME}\"" >> scripts/setlocalversion
    else
      sed -i '$d' scripts/setlocalversion
      echo "echo \"-${BRAND_NAME}\"" >> scripts/setlocalversion
    fi
  else
    sed -i '$d' scripts/setlocalversion
    echo "echo \"${K_VER}.${K_PATCH}.${K_SUB}-android15-${BRAND_NAME}\"" >> scripts/setlocalversion
  fi
  chmod +x scripts/setlocalversion
fi

# 8. Remove Bazel protected exports & clean -dirty flags
cd "$KERNEL_WS"
rm -rf common/android/abi_gki_protected_exports_*
if grep -q '"protected_exports_list"' common/BUILD.bazel; then
  perl -pi -e 's/^\s*"protected_exports_list"\s*:\s*"android\/abi_gki_protected_exports_aarch64",\s*$//;' common/BUILD.bazel
fi
if grep -q '^protected_modules = ' common/modules.bzl; then
  sed -i 's/protected_modules = \[.*\]/protected_modules = []/' common/modules.bzl
fi
if grep -q 'protected_module_names_list' common/BUILD.bazel; then
  perl -pi -e 's/^\s*protected_module_names_list\s*=\s*":[A-Za-z0-9_]*_protected_module_names",\s*$//;' common/BUILD.bazel
fi
if [ -f build/kernel/kleaf/impl/stamp.bzl ]; then
  if [ -z "$BRAND_NAME" ] && [ -n "${STOCK_SCMVERSION:-}" ]; then
    # Stamp exact stock GKI scmversion (-g38447e018c92-ab12829524) so Kleaf builds
    # literally 6.6.56-android15-8-g38447e018c92-ab12829524-4k without -dirty or SHA drift.
    sed -i "/stable_scmversion_cmd/s|-maybe-dirty|${STOCK_SCMVERSION}|g" build/kernel/kleaf/impl/stamp.bzl
    grep -Fq -- "$STOCK_SCMVERSION" build/kernel/kleaf/impl/stamp.bzl || {
      log_err "Failed to stamp stock scmversion '${STOCK_SCMVERSION}' into build/kernel/kleaf/impl/stamp.bzl"
      exit 1
    }
    log "[+] Stamped exact stock scmversion in Kleaf stamp.bzl: ${STOCK_SCMVERSION}"
  else
    sed -i '/stable_scmversion_cmd/s/-maybe-dirty//g' build/kernel/kleaf/impl/stamp.bzl
  fi
fi
sed -i 's/-dirty//' common/scripts/setlocalversion

BUILD_CFG="$COMMON/build.config.gki.aarch64"
if [ -f "$BUILD_CFG" ] && ! grep -q 'NX789J reproducible timestamp' "$BUILD_CFG"; then
  printf '\n# NX789J reproducible timestamp\nexport SOURCE_DATE_EPOCH=%q\nexport KBUILD_BUILD_TIMESTAMP=%q\n' \
    "$SOURCE_DATE_EPOCH" "$KBUILD_BUILD_TIMESTAMP" >> "$BUILD_CFG"
fi

git -C "$COMMON" add -A
git -C "$COMMON" diff --cached --quiet || git -C "$COMMON" commit -q -m "NX789J: Integrate ${VARIANT} on 6.6.56 (clean stamp)"

# 9. Compile GKI 6.6.56 kernel via Google Kleaf (Clang ThinLTO)
log "=================================================================="
log "[*] Compiling ${GKI_FAMILY} (${KERNEL_FULL_VER}) [${VARIANT}] for NX789J with Kleaf (ThinLTO)"
log "=================================================================="
cd "$KERNEL_WS"

BAZEL_CACHE_FLAGS=()
if [ -n "${BAZEL_DISK_CACHE:-}" ]; then
  mkdir -p "$BAZEL_DISK_CACHE"
  BAZEL_CACHE_FLAGS+=(--disk_cache="$BAZEL_DISK_CACHE")
fi
if [ -n "${BAZEL_REPO_CACHE:-}" ]; then
  mkdir -p "$BAZEL_REPO_CACHE"
  BAZEL_CACHE_FLAGS+=(--repository_cache="$BAZEL_REPO_CACHE")
fi

BUILD_START="$(date +%s)"
tools/bazel build \
  --lto=thin \
  --jobs="$(nproc)" \
  "${BAZEL_CACHE_FLAGS[@]}" \
  --defconfig_fragment=//common:nx789j_defconfig.fragment \
  //common:kernel_aarch64
log "[+] Kleaf build succeeded in $(( $(date +%s) - BUILD_START ))s"

IMAGE_PATH="$KERNEL_WS/bazel-bin/common/kernel_aarch64/Image"
[ -f "$IMAGE_PATH" ] || { log_err "Built Image not found at $IMAGE_PATH"; exit 1; }

CONFIG_OUT="$KERNEL_WS/bazel-bin/common/kernel_aarch64_config/out_dir/.config"
if [ ! -f "$CONFIG_OUT" ]; then
  CONFIG_OUT="$(find -L "$KERNEL_WS/bazel-bin/common" -maxdepth 4 -name .config -type f 2>/dev/null | head -n1 || true)"
fi
[ -f "$CONFIG_OUT" ] || { log_err "Built .config not found"; exit 1; }
cp "$CONFIG_OUT" "$OUT_DIR/built.config"

# 10. Post-build verification & strict zero-drift ABI gate against 6.6.56 abi_gki_aarch64.stg
VERIFY_ARGS=(
  --post-build
  --kernel-ws "$KERNEL_WS"
  --image "$IMAGE_PATH"
  --config "$CONFIG_OUT"
  --fragment "$FRAG_FILE"
  --variant "$VARIANT"
  --out-dir "$OUT_DIR"
  --expected-date "$KBUILD_BUILD_TIMESTAMP"
)
if [ -z "$BRAND_NAME" ] && [ -n "${STOCK_UNAME:-}" ]; then
  VERIFY_ARGS+=(--expected-uts "$STOCK_UNAME")
fi
bash "$REPO_ROOT/scripts/verify.sh" "${VERIFY_ARGS[@]}"

BUILT_UTS="$(strings "$IMAGE_PATH" | grep -E "^Linux version ${K_VER}\.${K_PATCH}\." | head -n1 || true)"
log "[+] Built kernel banner: ${BUILT_UTS:-unknown}"

# 11. Package AnyKernel3 ZIP, Image.gz, AVB v4 boot.img, and SHA256SUMS.txt
BUILT_UNAME="$(printf '%s\n' "$BUILT_UTS" | awk '{print $3}')"
bash "$REPO_ROOT/scripts/package.sh" \
  --image "$IMAGE_PATH" \
  --out-dir "$OUT_DIR" \
  --kernel-ver "$KERNEL_FULL_VER" \
  --kernel-uname "${BUILT_UNAME:-$STOCK_UNAME}" \
  --variant "$VARIANT" \
  --patch-level "$OS_PATCH_LEVEL" \
  --os-version "$OS_VERSION" \
  --ksu-version "$KSU_VERSION" \
  --ksu-tag "$KSU_TAG" \
  --ksu-uapi-version "$KSU_UAPI_VERSION" \
  --susfs-version "$SUSFS_VERSION" \
  --nomount-version "$NOMOUNT_VERSION" \
  --kernel-ws "$KERNEL_WS" \
  --build-boot-img "$BUILD_BOOT_IMG"

# Save structured build metadata
{
  printf 'DEVICE=%q\n' "$TARGET_DEVICE"
  printf 'GKI_FAMILY=%q\n' "$GKI_FAMILY"
  printf 'KERNEL_FULL_VER=%q\n' "$KERNEL_FULL_VER"
  printf 'OS_PATCH_LEVEL=%q\n' "$OS_PATCH_LEVEL"
  printf 'STOCK_TAG=%q\n' "$STOCK_TAG"
  printf 'KMI_GEN=%q\n' "$KMI_GEN"
  printf 'VARIANT=%q\n' "$VARIANT"
  printf 'KERNEL_SOURCE_COMMIT=%q\n' "$KERNEL_SOURCE_COMMIT"
  printf 'KSU_VERSION=%q\n' "$KSU_VERSION"
  printf 'KSU_TAG=%q\n' "$KSU_TAG"
  printf 'KSU_UAPI_VERSION=%q\n' "$KSU_UAPI_VERSION"
  printf 'KSU_COMMIT=%q\n' "$KSU_RESOLVED_COMMIT"
  printf 'KSU_UPSTREAM_BASE=%q\n' "$KSU_UPSTREAM_BASE"
  printf 'SUSFS_VERSION=%q\n' "$SUSFS_VERSION"
  printf 'SUSFS_COMMIT=%q\n' "$SUSFS_RESOLVED_COMMIT"
  printf 'NOMOUNT_VERSION=%q\n' "$NOMOUNT_VERSION"
  printf 'NOMOUNT_COMMIT=%q\n' "$NOMOUNT_RESOLVED_COMMIT"
  printf 'BP_PATCHES_COMMIT=%q\n' "$BP_PATCHES_RESOLVED_COMMIT"
  printf 'OS_VERSION=%q\n' "$OS_VERSION"
  printf 'APPLIED_CVE_COUNT=%q\n' "$APPLIED_CVE_COUNT"
  printf 'SEQ_LSEEK_GUARD=%q\n' "$SEQ_LSEEK_GUARD"
  printf 'S2IDLE_WAKE_FIX=%q\n' "$S2IDLE_WAKE_FIX"
  printf 'BUILT_UTS=%q\n' "$BUILT_UTS"
} > "$OUT_DIR/build_metadata.env"

TOTAL_SECS="$(( $(date +%s) - PIPELINE_START ))"
log "=================================================================="
log "[+] NX789J 6.6.56 build & verification complete in ${TOTAL_SECS}s. Artifacts in $OUT_DIR:"
ls -lh "$OUT_DIR"
log "=================================================================="
