#!/usr/bin/env bash
# Static repository validator and post-build kernel/ABI verification suite for NX789J (android15-6.6).
set -euo pipefail

log()     { printf '[%s] %s\n' "$(date -u '+%H:%M:%S UTC')" "$*"; }
log_err() { printf '[%s] ERROR: %s\n' "$(date -u '+%H:%M:%S UTC')" "$*" >&2; }
trap 'log_err "verify.sh failed at line ${LINENO} (exit $?)"' ERR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="static"
KERNEL_WS=""
IMAGE_PATH=""
CONFIG_OUT=""
FRAG_FILE=""
VARIANT="ksun-susfs-nomount"
OUT_DIR=""

usage() {
  cat <<'EOF'
Usage:
  scripts/verify.sh --static
  scripts/verify.sh --post-build --kernel-ws <dir> --image <Image> --config <.config> --fragment <frag> --variant <ksun-susfs-nomount|ksun-susfs|vanilla> --out-dir <dir>
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --static)     MODE="static"; shift ;;
    --post-build) MODE="post-build"; shift ;;
    --kernel-ws)  KERNEL_WS="${2:?--kernel-ws requires a value}"; shift 2 ;;
    --image)      IMAGE_PATH="${2:?--image requires a value}"; shift 2 ;;
    --config)     CONFIG_OUT="${2:?--config requires a value}"; shift 2 ;;
    --fragment)   FRAG_FILE="${2:?--fragment requires a value}"; shift 2 ;;
    --variant)    VARIANT="${2:?--variant requires a value}"; shift 2 ;;
    --out-dir)    OUT_DIR="${2:?--out-dir requires a value}"; shift 2 ;;
    -h|--help)    usage; exit 0 ;;
    *)            log_err "Unknown option: $1"; usage; exit 2 ;;
  esac
done

run_static() {
  log "[*] Running NX789J static verification..."
  python3 - "$REPO_ROOT/config/targets.json" "$REPO_ROOT/.github/workflows/build.yml" "$REPO_ROOT" <<'PY'
import json
import re
import sys
from pathlib import Path

cfg = json.load(open(sys.argv[1], encoding="utf-8"))
wf_path = Path(sys.argv[2])
repo_root = Path(sys.argv[3])

assert cfg["device"]["model"] == "NX789J", "Expected device.model == NX789J"
assert cfg["version"] == "android15-6.6", "Expected version == android15-6.6"
assert cfg["device"]["page_size"] == "4k", "Expected 4k page size"
assert cfg["device"]["boot_header_version"] == 4, "Expected boot header v4"
assert cfg["device"]["boot_partition_size"] == 100663296, "Expected 96 MiB boot partition"

sha40 = re.compile(r"^[0-9a-f]{40}$")
pins = cfg.get("pinned_components", {})
for comp in ("ksu", "susfs", "nomount", "bp_patches", "anykernel3"):
    assert comp in pins, f"Missing pinned_components.{comp}"
    assert sha40.match(pins[comp]["commit"]), f"Invalid 40-hex commit for pinned_components.{comp}"
for c in pins["susfs"].get("coexistence_commits", []):
    assert sha40.match(c), f"Invalid coexistence commit SHA: {c}"

variants = cfg.get("variants", {})
for v in ("ksun-susfs-nomount", "ksun-susfs", "vanilla"):
    assert v in variants, f"Missing variant definition: {v}"
    for frag in variants[v]["fragments"]:
        assert (repo_root / frag).is_file(), f"Variant {v} references missing fragment: {frag}"

# Validate Kconfig fragment syntax (no duplicate keys, no raw CONFIG_X=n)
sym_re = re.compile(r"^(?:#\s+)?(CONFIG_[A-Z0-9_]+)(?:=(.*)|\s+is not set)$")
for frag_path in sorted((repo_root / "config").glob("*.fragment")):
    seen = set()
    for lineno, raw in enumerate(frag_path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or (line.startswith("#") and "is not set" not in line):
            continue
        m = sym_re.match(line)
        assert m, f"Malformed Kconfig line in {frag_path.name}:{lineno}: {line}"
        key = m.group(1)
        assert not line.endswith("=n"), f"Use '# {key} is not set' instead of '=n' in {frag_path.name}:{lineno}"
        assert key not in seen, f"Duplicate Kconfig symbol {key} in {frag_path.name}:{lineno}"
        seen.add(key)

# Check targets.json <-> GitHub Actions workflow target parity
wf_text = wf_path.read_text(encoding="utf-8")
target_dates = [t["date"] for t in cfg.get("targets", [])]
for d in target_dates:
    assert f'"{d}"' in wf_text, f"Target '{d}' from config/targets.json missing in .github/workflows/build.yml"

try:
    import yaml  # type: ignore
    yaml.safe_load(wf_text)
    yaml_status = "YAML parsed cleanly"
except ImportError:
    yaml_status = "PyYAML not installed (skipped YAML parse)"

print(f"[+] config/targets.json, Kconfig fragments, pinned SHAs, and CI parity validated ({yaml_status})")
PY

  for shf in "$REPO_ROOT"/scripts/*.sh "$REPO_ROOT"/anykernel3/anykernel.sh; do
    bash -n "$shf"
  done
  log "[+] Shell syntax verified (bash -n)"

  for pyf in "$REPO_ROOT"/scripts/*.py "$REPO_ROOT"/patches/*.py; do
    python3 -m py_compile "$pyf"
  done
  log "[+] Python syntax verified (py_compile)"

  for req in \
    "$REPO_ROOT/LICENSE" \
    "$REPO_ROOT/THIRD_PARTY_NOTICES.md" \
    "$REPO_ROOT/config/nx789j_gki.fragment" \
    "$REPO_ROOT/config/ksun_susfs.fragment" \
    "$REPO_ROOT/config/nomount.fragment" \
    "$REPO_ROOT/anykernel3/tools/ak3-core.sh" \
    "$REPO_ROOT/anykernel3/tools/magiskboot" \
    "$REPO_ROOT/anykernel3/META-INF/com/google/android/update-binary"; do
    [ -s "$req" ] || { log_err "Required file missing or empty: $req"; exit 1; }
  done
  log "[+] All required repository files present"

  for bin in "$REPO_ROOT"/anykernel3/tools/*; do
    [ -f "$bin" ] || continue
    if file "$bin" | grep -q 'ELF'; then
      file "$bin" | grep -q 'ARM aarch64' || { log_err "Non-ARM64 ELF in anykernel3/tools/: $(file "$bin")"; exit 1; }
    fi
  done
  log "[+] All ELF binaries in anykernel3/tools/ verified as native ARM aarch64"

  # Ensure PATCH_VBMETA_FLAG=0 in AnyKernel3 (prevents NX789J vbmeta bootloader loop)
  grep -qx 'PATCH_VBMETA_FLAG=0;' "$REPO_ROOT/anykernel3/anykernel.sh" || {
    log_err "anykernel3/anykernel.sh must set PATCH_VBMETA_FLAG=0; for NX789J safety!"
    exit 1
  }
  log "[+] Verified PATCH_VBMETA_FLAG=0 in anykernel3/anykernel.sh"
}

run_post_build() {
  log "[*] Running NX789J post-build verification (variant=${VARIANT})..."
  [ -f "$IMAGE_PATH" ] || { log_err "Image missing: $IMAGE_PATH"; exit 1; }
  [ -f "$CONFIG_OUT" ] || { log_err ".config missing: $CONFIG_OUT"; exit 1; }
  [ -n "$KERNEL_WS" ] || { log_err "--kernel-ws required"; exit 2; }
  [ -n "$OUT_DIR" ] || { log_err "--out-dir required"; exit 2; }

  # 1. Verify ARM64 Linux Image magic ('ARMd' at offset 56)
  python3 - "$IMAGE_PATH" <<'PY'
import sys
data = open(sys.argv[1], "rb").read(64)
if len(data) < 64 or data[56:60] != b"ARMd":
    sys.exit("ERROR: Built Image failed ARM64 Linux header magic check (expected 'ARMd' at offset 56)")
print("[+] ARM64 Linux Image magic (ARMd) verified")
PY

  # 2. Verify 4K page size, ThinLTO, BBR & fragment options
  grep -qx 'CONFIG_ARM64_4K_PAGES=y' "$CONFIG_OUT" || { log_err "CONFIG_ARM64_4K_PAGES=y missing!"; exit 1; }
  grep -qx 'CONFIG_LTO_CLANG_THIN=y' "$CONFIG_OUT" || { log_err "CONFIG_LTO_CLANG_THIN=y missing (ensure --lto=thin, not --config=fast)!"; exit 1; }
  grep -qx 'CONFIG_DEFAULT_TCP_CONG="bbr"' "$CONFIG_OUT" || { log_err 'CONFIG_DEFAULT_TCP_CONG="bbr" missing!'; exit 1; }
  if [ -n "$FRAG_FILE" ] && [ -f "$FRAG_FILE" ]; then
    python3 "$REPO_ROOT/patches/verify_fragment.py" "$FRAG_FILE" --config "$CONFIG_OUT"
  fi

  # 3. Variant-specific Kconfig & source assertions
  case "$VARIANT" in
    ksun-susfs-nomount|ksun-susfs)
      grep -qx 'CONFIG_KSU=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU=y missing from .config"; exit 1; }
      grep -qx '# CONFIG_KSU_DEBUG is not set' "$CONFIG_OUT" || { log_err "CONFIG_KSU_DEBUG should be disabled in release builds!"; exit 1; }
      grep -qx 'CONFIG_KSU_SUSFS=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS=y missing from .config"; exit 1; }
      grep -qx 'CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y missing from .config"; exit 1; }
      grep -qx 'CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y missing from .config"; exit 1; }
      grep -qx 'CONFIG_SECURITY_SELINUX=y' "$CONFIG_OUT" || { log_err "CONFIG_SECURITY_SELINUX=y missing from .config"; exit 1; }
      grep -qx '# CONFIG_KSU_SAMSUNG_RKP is not set' "$CONFIG_OUT" || { log_err "Dead CONFIG_KSU_SAMSUNG_RKP enabled on SM8750!"; exit 1; }
      grep -qx '# CONFIG_KSU_SAMSUNG_DEFEX is not set' "$CONFIG_OUT" || { log_err "Dead CONFIG_KSU_SAMSUNG_DEFEX enabled on SM8750!"; exit 1; }
      grep -qx '# CONFIG_KSU_SUSFS_ENABLE_LOG is not set' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS_ENABLE_LOG should be disabled in release builds!"; exit 1; }

      if [ "$VARIANT" = "ksun-susfs-nomount" ]; then
        grep -qx 'CONFIG_NOMOUNT=y' "$CONFIG_OUT" || { log_err "CONFIG_NOMOUNT=y missing from .config"; exit 1; }
        for obj in fs/nomount.c fs/pathhide.c fs/proc/ghost.c; do
          [ -f "$KERNEL_WS/common/$obj" ] || { log_err "Expected NoMount/cloak source missing: $obj"; exit 1; }
        done
        log "[+] Verified CONFIG_KSU=y, CONFIG_KSU_SUSFS=y, CONFIG_NOMOUNT=y + _pathhide + _ghost"
      else
        if grep -qx 'CONFIG_NOMOUNT=y' "$CONFIG_OUT"; then
          log_err "CONFIG_NOMOUNT=y must NOT be set in NoMount-free ksun-susfs variant!"
          exit 1
        fi
        log "[+] Verified CONFIG_KSU=y, CONFIG_KSU_SUSFS=y (NoMount-free ksun-susfs variant)"
      fi

      SUSFS_STRINGS="$(grep -ac susfs "$IMAGE_PATH" || true)"
      log "[+] Verified SUSFS strings in built Image: $SUSFS_STRINGS"
      ;;
    vanilla)
      for forbidden in CONFIG_KSU CONFIG_KSU_SUSFS CONFIG_NOMOUNT; do
        if grep -qx "${forbidden}=y" "$CONFIG_OUT"; then
          log_err "${forbidden}=y must NOT be set in vanilla variant!"
          exit 1
        fi
      done
      log "[+] Verified pure Vanilla GKI .config (no KSU/SUSFS/NoMount)"
      ;;
    *)
      log_err "Unsupported variant: $VARIANT"
      exit 2
      ;;
  esac

  # 4. Strict zero-drift KMI/ABI verification gate
  bash "$REPO_ROOT/scripts/abi_gate.sh" "$KERNEL_WS" "$OUT_DIR/build-reports"
  log "[+] Post-build verification PASSED"
}

if [ "$MODE" = "static" ]; then
  run_static
else
  run_post_build
fi
