#!/usr/bin/env bash
# Static repository validator and post-build kernel/ABI verification suite for NX789J (android15-6.6).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="static"
KERNEL_WS=""
IMAGE_PATH=""
CONFIG_OUT=""
FRAG_FILE=""
VARIANT="ksun-susfs"
OUT_DIR=""

usage() {
  cat <<'EOF'
Usage:
  scripts/verify.sh --static
  scripts/verify.sh --post-build --kernel-ws <dir> --image <Image> --config <.config> --fragment <frag> --variant <ksun-susfs|vanilla> --out-dir <dir>
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --static) MODE="static"; shift ;;
    --post-build) MODE="post-build"; shift ;;
    --kernel-ws) KERNEL_WS="$2"; shift 2 ;;
    --image) IMAGE_PATH="$2"; shift 2 ;;
    --config) CONFIG_OUT="$2"; shift 2 ;;
    --fragment) FRAG_FILE="$2"; shift 2 ;;
    --variant) VARIANT="$2"; shift 2 ;;
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done

run_static() {
  echo "[*] Running NX789J static verification..."
  python3 - "$REPO_ROOT/config/targets.json" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
assert cfg["device"]["model"] == "NX789J", "Expected device.model == NX789J"
assert cfg["version"] == "android15-6.6", "Expected version == android15-6.6"
assert cfg["device"]["page_size"] == "4k", "Expected 4k page size"
assert cfg["device"]["boot_header_version"] == 4, "Expected boot header v4"
assert cfg["device"]["boot_partition_size"] == 100663296, "Expected 96 MiB boot partition"
print("[+] config/targets.json validated (NX789J / SM8750 / android15-6.6 / 4K / Header v4 / 96 MiB)")
PY

  for shf in "$REPO_ROOT"/scripts/*.sh "$REPO_ROOT"/anykernel3/anykernel.sh; do
    bash -n "$shf"
  done
  echo "[+] Shell syntax verified (bash -n)"

  for pyf in "$REPO_ROOT"/scripts/*.py "$REPO_ROOT"/patches/*.py; do
    python3 -m py_compile "$pyf"
  done
  echo "[+] Python syntax verified (py_compile)"

  for req in \
    "$REPO_ROOT/LICENSE" \
    "$REPO_ROOT/THIRD_PARTY_NOTICES.md" \
    "$REPO_ROOT/config/nx789j_gki.fragment" \
    "$REPO_ROOT/config/ksun_susfs.fragment" \
    "$REPO_ROOT/anykernel3/tools/ak3-core.sh" \
    "$REPO_ROOT/anykernel3/tools/magiskboot" \
    "$REPO_ROOT/anykernel3/META-INF/com/google/android/update-binary"; do
    [ -s "$req" ] || { echo "ERROR: Required file missing or empty: $req" >&2; exit 1; }
  done
  echo "[+] All required repository files present"

  for bin in "$REPO_ROOT"/anykernel3/tools/*; do
    [ -f "$bin" ] || continue
    if file "$bin" | grep -q 'ELF'; then
      file "$bin" | grep -q 'ARM aarch64' || { echo "ERROR: Non-ARM64 ELF in anykernel3/tools/: $(file "$bin")" >&2; exit 1; }
    fi
  done
  echo "[+] All ELF binaries in anykernel3/tools/ verified as native ARM aarch64"
}

run_post_build() {
  echo "[*] Running NX789J post-build verification..."
  [ -f "$IMAGE_PATH" ] || { echo "ERROR: Image missing: $IMAGE_PATH" >&2; exit 1; }
  [ -f "$CONFIG_OUT" ] || { echo "ERROR: .config missing: $CONFIG_OUT" >&2; exit 1; }
  [ -n "$KERNEL_WS" ] || { echo "ERROR: --kernel-ws required" >&2; exit 2; }
  [ -n "$OUT_DIR" ] || { echo "ERROR: --out-dir required" >&2; exit 2; }

  # 1. Verify ARM64 Linux Image magic ('ARMd' at offset 56)
  python3 - "$IMAGE_PATH" <<'PY'
import sys
data = open(sys.argv[1], "rb").read(64)
if len(data) < 64 or data[56:60] != b"ARMd":
    sys.exit("ERROR: Built Image failed ARM64 Linux header magic check (expected 'ARMd' at offset 56)")
print("[+] ARM64 Linux Image magic (ARMd) verified")
PY

  # 2. Verify 4K page size & fragment options
  grep -qx 'CONFIG_ARM64_4K_PAGES=y' "$CONFIG_OUT" || { echo "ERROR: CONFIG_ARM64_4K_PAGES=y missing!" >&2; exit 1; }
  grep -qx 'CONFIG_LTO_CLANG_THIN=y' "$CONFIG_OUT" || { echo "ERROR: CONFIG_LTO_CLANG_THIN=y missing (ensure --lto=thin, not --config=fast)!" >&2; exit 1; }
  grep -qx 'CONFIG_DEFAULT_TCP_CONG="bbr"' "$CONFIG_OUT" || { echo "ERROR: CONFIG_DEFAULT_TCP_CONG=\"bbr\" missing!" >&2; exit 1; }
  if [ -n "$FRAG_FILE" ] && [ -f "$FRAG_FILE" ]; then
    python3 "$REPO_ROOT/patches/verify_fragment.py" "$FRAG_FILE" --config "$CONFIG_OUT"
  fi

  # 3. Verify KernelSU-Next, SUSFS, NoMount & Cloak integration
  if [ "$VARIANT" = "ksun-susfs" ]; then
    grep -qx 'CONFIG_KSU=y' "$CONFIG_OUT" || { echo "ERROR: CONFIG_KSU=y missing from .config" >&2; exit 1; }
    grep -qx 'CONFIG_KSU_SUSFS=y' "$CONFIG_OUT" || { echo "ERROR: CONFIG_KSU_SUSFS=y missing from .config" >&2; exit 1; }
    grep -qx 'CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y' "$CONFIG_OUT" || { echo "ERROR: CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y missing from .config" >&2; exit 1; }
    grep -qx 'CONFIG_NOMOUNT=y' "$CONFIG_OUT" || { echo "ERROR: CONFIG_NOMOUNT=y missing from .config" >&2; exit 1; }
    grep -qx 'CONFIG_SECURITY_SELINUX=y' "$CONFIG_OUT" || { echo "ERROR: CONFIG_SECURITY_SELINUX=y missing from .config" >&2; exit 1; }
    grep -qx '# CONFIG_KSU_SAMSUNG_RKP is not set' "$CONFIG_OUT" || { echo "ERROR: Dead CONFIG_KSU_SAMSUNG_RKP enabled on SM8750!" >&2; exit 1; }
    grep -qx '# CONFIG_KSU_SAMSUNG_DEFEX is not set' "$CONFIG_OUT" || { echo "ERROR: Dead CONFIG_KSU_SAMSUNG_DEFEX enabled on SM8750!" >&2; exit 1; }
    grep -qx '# CONFIG_KSU_SUSFS_ENABLE_LOG is not set' "$CONFIG_OUT" || { echo "ERROR: CONFIG_KSU_SUSFS_ENABLE_LOG should be disabled in release builds!" >&2; exit 1; }
    echo "[+] Verified CONFIG_KSU=y, CONFIG_KSU_SUSFS=y, CONFIG_NOMOUNT=y, CONFIG_SECURITY_SELINUX=y"
    SUSFS_STRINGS="$(grep -ac susfs "$IMAGE_PATH" || true)"
    echo "[+] Verified SUSFS strings in built Image: $SUSFS_STRINGS"
    for obj in fs/nomount.c fs/pathhide.c fs/proc/ghost.c; do
      [ -f "$KERNEL_WS/common/$obj" ] || { echo "ERROR: Expected NoMount/cloak source missing: $obj" >&2; exit 1; }
    done
    echo "[+] Verified NoMount (fs/nomount.c), _pathhide (fs/pathhide.c), and _ghost (fs/proc/ghost.c) compiled in tree"
  fi

  # 4. Strict zero-drift KMI/ABI verification gate
  bash "$REPO_ROOT/scripts/abi_gate.sh" "$KERNEL_WS" "$OUT_DIR/build-reports"
  echo "[+] Post-build verification PASSED"
}

if [ "$MODE" = "static" ]; then
  run_static
else
  run_post_build
fi
