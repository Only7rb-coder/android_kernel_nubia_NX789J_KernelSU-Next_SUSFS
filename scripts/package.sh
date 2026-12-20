#!/usr/bin/env bash
# Package compiled ARM64 GKI 6.6.56 Image for Nubia RedMagic 10 Pro (NX789J) into:
#   - AnyKernel3 flashable ZIP (slot-aware, automatic stock boot backup, dynamic banner)
#   - Compressed Image.gz
#   - Pure GKI Header v4 boot.img with AVB hash footer (96 MiB = 100663296 bytes)
#   - SHA256SUMS.txt
set -euo pipefail

log()     { printf '[%s] %s\n' "$(date -u '+%H:%M:%S UTC')" "$*"; }
log_err() { printf '[%s] ERROR: %s\n' "$(date -u '+%H:%M:%S UTC')" "$*" >&2; }
trap 'log_err "package.sh failed at line ${LINENO} (exit $?)"' ERR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BOOT_PART_SIZE=100663296

IMAGE_PATH=""
OUT_DIR=""
KERNEL_FULL_VER=""
KERNEL_UNAME=""
VARIANT="ksun-susfs"
OS_PATCH_LEVEL="2024-11"
OS_VERSION="15"
KSU_VERSION=""
KSU_TAG=""
KSU_UAPI_VERSION="5"
SUSFS_VERSION=""
NOMOUNT_VERSION=""
KERNEL_WS=""
BUILD_BOOT_IMG="true"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --image)            IMAGE_PATH="${2:?--image requires a value}"; shift 2 ;;
    --out-dir)          OUT_DIR="${2:?--out-dir requires a value}"; shift 2 ;;
    --kernel-ver)       KERNEL_FULL_VER="${2:?--kernel-ver requires a value}"; shift 2 ;;
    --kernel-uname)     KERNEL_UNAME="${2?--kernel-uname requires a value}"; shift 2 ;;
    --variant)          VARIANT="${2:?--variant requires a value}"; shift 2 ;;
    --patch-level)      OS_PATCH_LEVEL="${2:?--patch-level requires a value}"; shift 2 ;;
    --os-version)       OS_VERSION="${2?--os-version requires a value}"; shift 2 ;;
    --ksu-version)      KSU_VERSION="${2?--ksu-version requires a value}"; shift 2 ;;
    --ksu-tag)          KSU_TAG="${2?--ksu-tag requires a value}"; shift 2 ;;
    --ksu-uapi-version) KSU_UAPI_VERSION="${2:?--ksu-uapi-version requires a value}"; shift 2 ;;
    --susfs-version)    SUSFS_VERSION="${2?--susfs-version requires a value}"; shift 2 ;;
    --nomount-version)  NOMOUNT_VERSION="${2?--nomount-version requires a value}"; shift 2 ;;
    --kernel-ws)        KERNEL_WS="${2?--kernel-ws requires a value}"; shift 2 ;;
    --build-boot-img)   BUILD_BOOT_IMG="${2:?--build-boot-img requires a value}"; shift 2 ;;
    *)                  log_err "Unknown arg: $1"; exit 2 ;;
  esac
done

[ -f "$IMAGE_PATH" ] || { log_err "Image not found at $IMAGE_PATH"; exit 1; }
[ -n "$OUT_DIR" ] || { log_err "--out-dir required"; exit 2; }
[ -n "$KERNEL_FULL_VER" ] || { log_err "--kernel-ver required"; exit 2; }

mkdir -p "$OUT_DIR"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

case "$VARIANT" in
  ksun-susfs)
    TAG_SUFFIX="KSUN_SUSFS"
    DISPLAY_VARIANT="KSUN + Hardened SUSFS"
    ;;
  ksun-only)
    TAG_SUFFIX="KSUN_ONLY"
    DISPLAY_VARIANT="KSUN Only - Most Stable"
    ;;
  ksun-susfs-nomount)
    TAG_SUFFIX="KSUN_SUSFS_NOMOUNT"
    DISPLAY_VARIANT="KSUN + SUSFS + NoMount (Experimental)"
    ;;
  vanilla)
    TAG_SUFFIX="Vanilla"
    DISPLAY_VARIANT="Vanilla GKI"
    ;;
  *)
    log_err "Unsupported variant: $VARIANT"
    exit 2
    ;;
esac

ZIP_NAME="AK3_NX789J_Android15_${KERNEL_FULL_VER}_${TAG_SUFFIX}.zip"
IMG_GZ_NAME="Image_NX789J_${KERNEL_FULL_VER}_${TAG_SUFFIX}.gz"
BOOT_IMG_NAME="boot_NX789J_Android15_${KERNEL_FULL_VER}_${TAG_SUFFIX}.img"

# 1. Stage AnyKernel3 directory and stamp dynamic kernel.string
cp -a "$REPO_ROOT/anykernel3/." "$WORK/ak3/"
cp "$IMAGE_PATH" "$WORK/ak3/Image"

KERNEL_STRING="NX789J Android 15 GKI ${KERNEL_FULL_VER} (${DISPLAY_VARIANT})"
sed -i "s|^kernel\.string=.*|kernel.string=${KERNEL_STRING}|" "$WORK/ak3/anykernel.sh"

{
  echo "Device   : Nubia RedMagic 10 Pro (NX789J / NX789S / SM8750 / sun)"
  echo "Kernel   : ${KERNEL_UNAME:-${KERNEL_FULL_VER}-android15-8-g38447e018c92-ab12829524-4k}"
  echo "Variant  : ${TAG_SUFFIX}"
  if [ "$VARIANT" = "ksun-only" ]; then
    echo "KSU-Next : ${KSU_TAG:-dev} (code ${KSU_VERSION:-unknown}, UAPI v${KSU_UAPI_VERSION:-5}, Pure Kprobes/LSM — Most Stable)"
    echo "SUSFS    : Disabled (stock 6.6.56 VFS untouched)"
    echo "NoMount  : Disabled"
  elif [ "$VARIANT" = "ksun-susfs" ]; then
    echo "KSU-Next : ${KSU_TAG:-dev} (code ${KSU_VERSION:-unknown}, UAPI v${KSU_UAPI_VERSION:-5}, Inline Hooks, freezable-wq hardened)"
    echo "SUSFS    : ${SUSFS_VERSION:-v2.4.0} (VFS/RCU/readdir/faccessat/fsnotify hardened, extended kallsyms hiding)"
    echo "NoMount  : Disabled (Recommended Daily Driver)"
  elif [ "$VARIANT" = "ksun-susfs-nomount" ]; then
    echo "KSU-Next : ${KSU_TAG:-dev} (code ${KSU_VERSION:-unknown}, UAPI v${KSU_UAPI_VERSION:-5}, Inline Hooks)"
    echo "SUSFS    : ${SUSFS_VERSION:-v2.4.0} (VFS/suspend hardened)"
    echo "NoMount  : v${NOMOUNT_VERSION:-unknown} (OPTIONAL/EXPERIMENTAL Hookless Prism VFS + _hook/_pathhide/_ghost)"
  else
    echo "Root     : None (Pure Stock AOSP 6.6.56 Vanilla GKI)"
  fi
  echo "PM Fix   : s2idle wake-storm guard + seq_lseek NULL guard + 6.6 CVE backports"
  if [ -n "${KBUILD_BUILD_TIMESTAMP:-}" ]; then
    echo "Built    : ${KBUILD_BUILD_TIMESTAMP}"
  elif [[ "${SOURCE_DATE_EPOCH:-}" =~ ^[0-9]+$ ]]; then
    echo "Built    : $(LC_ALL=C date -u -d "@${SOURCE_DATE_EPOCH}")"
  else
    echo "Built    : $(LC_ALL=C date -u '+%Y-%m-%d %H:%M UTC')"
  fi
} > "$WORK/ak3/build_info.txt"

chmod 0755 "$WORK/ak3/anykernel.sh" "$WORK/ak3/META-INF/com/google/android/update-binary"
chmod 0755 "$WORK/ak3/tools/"*

# Guard against non-ARM64 ELF binaries (SM8750 / Snapdragon 8 Elite is 64-bit-only AArch64)
for tool_bin in "$WORK/ak3/tools/"*; do
  [ -f "$tool_bin" ] || continue
  if file "$tool_bin" | grep -q "ELF"; then
    if ! file "$tool_bin" | grep -q "ARM aarch64"; then
      log_err "Non-ARM64 ELF detected in anykernel3/tools/: $(file "$tool_bin")"
      exit 1
    fi
  fi
done

log "[*] Creating AnyKernel3 zip: $ZIP_NAME"
(
  cd "$WORK/ak3"
  zip -r6 -X "$OUT_DIR/$ZIP_NAME" . -x '*.git*'
)

# 2. Compressed ARM64 Image.gz
log "[*] Creating compressed kernel image: $IMG_GZ_NAME"
gzip -9 -c "$IMAGE_PATH" > "$OUT_DIR/$IMG_GZ_NAME"

# 3. Pure GKI v4 boot.img with AVB hash footer (96 MiB = 100663296 bytes on NX789J)
if [ "$BUILD_BOOT_IMG" = "true" ]; then
  log "[*] Packing pure GKI v4 boot.img: $BOOT_IMG_NAME"
  PATCH_YM="$OS_PATCH_LEVEL"
  [[ "$PATCH_YM" =~ ^[0-9]{4}-[0-9]{2}$ ]] || PATCH_YM="2024-11"
  python3 "$REPO_ROOT/scripts/mkbootimg_v4.py" \
    "$IMAGE_PATH" "$OUT_DIR/$BOOT_IMG_NAME" \
    --max-size "$BOOT_PART_SIZE"

  AVBTOOL=""
  if [ -n "$KERNEL_WS" ] && [ -d "$KERNEL_WS" ]; then
    AVBTOOL="$(find "$KERNEL_WS/prebuilts" "$KERNEL_WS/build" "$KERNEL_WS/external" \
      -maxdepth 6 \( -name avbtool -o -name avbtool.py \) -type f 2>/dev/null | head -n1 || true)"
  fi
  if [ -z "$AVBTOOL" ] && command -v avbtool >/dev/null 2>&1; then
    AVBTOOL="$(command -v avbtool)"
  fi

  if [ -n "$AVBTOOL" ]; then
    log "[*] Applying AVB hash footer (96 MiB, ALGORITHM NONE) using $AVBTOOL"
    [ -n "$OS_VERSION" ] || OS_VERSION="15"
    AVB_RUNNER=("$AVBTOOL")
    [[ "$AVBTOOL" == *.py ]] && AVB_RUNNER=(python3 "$AVBTOOL")
    "${AVB_RUNNER[@]}" add_hash_footer \
      --image "$OUT_DIR/$BOOT_IMG_NAME" \
      --partition_name boot \
      --partition_size "$BOOT_PART_SIZE" \
      --algorithm NONE \
      --prop "com.android.build.boot.os_version:${OS_VERSION}" \
      --prop "com.android.build.boot.security_patch:${PATCH_YM}-05"

    FINAL_SIZE="$(wc -c < "$OUT_DIR/$BOOT_IMG_NAME" | tr -d ' ')"
    if [ "$FINAL_SIZE" -ne "$BOOT_PART_SIZE" ]; then
      log_err "Expected AVB-padded boot.img size ${BOOT_PART_SIZE} bytes, got ${FINAL_SIZE} bytes"
      exit 1
    fi
    log "[+] AVB hash footer applied to $BOOT_IMG_NAME (${FINAL_SIZE} bytes)"
  else
    log "[!] avbtool not found; $BOOT_IMG_NAME left as unsigned GKI v4 boot image (prefer AnyKernel3 ZIP)"
  fi
fi

# 4. Generate & verify SHA256SUMS.txt
log "[*] Generating SHA256SUMS.txt"
(
  cd "$OUT_DIR"
  SUM_FILES=("$ZIP_NAME" "$IMG_GZ_NAME")
  [ -f "$BOOT_IMG_NAME" ] && SUM_FILES+=("$BOOT_IMG_NAME")
  sha256sum "${SUM_FILES[@]}" > SHA256SUMS.txt
  sha256sum -c SHA256SUMS.txt
)

log "[+] Packaging complete in $OUT_DIR"
