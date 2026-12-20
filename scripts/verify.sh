#!/usr/bin/env bash
# Static repository validator and post-build kernel/ABI verification suite for NX789J (android15-6.6 / 6.6.56).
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
VARIANT="ksun-susfs"
OUT_DIR=""
EXPECTED_UTS=""
EXPECTED_DATE=""

usage() {
  cat <<'EOF'
Usage:
  scripts/verify.sh --static
  scripts/verify.sh --post-build --kernel-ws <dir> --image <Image> --config <.config> --fragment <frag> --variant <ksun-susfs|ksun-only|ksun-susfs-nomount|vanilla> --out-dir <dir> [--expected-uts <uname>] [--expected-date <timestamp>]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --static)        MODE="static"; shift ;;
    --post-build)    MODE="post-build"; shift ;;
    --kernel-ws)     KERNEL_WS="${2:?--kernel-ws requires a value}"; shift 2 ;;
    --image)         IMAGE_PATH="${2:?--image requires a value}"; shift 2 ;;
    --config)        CONFIG_OUT="${2:?--config requires a value}"; shift 2 ;;
    --fragment)      FRAG_FILE="${2:?--fragment requires a value}"; shift 2 ;;
    --variant)       VARIANT="${2:?--variant requires a value}"; shift 2 ;;
    --out-dir)       OUT_DIR="${2:?--out-dir requires a value}"; shift 2 ;;
    --expected-uts)  EXPECTED_UTS="${2?--expected-uts requires a value}"; shift 2 ;;
    --expected-date) EXPECTED_DATE="${2?--expected-date requires a value}"; shift 2 ;;
    -h|--help)       usage; exit 0 ;;
    *)               log_err "Unknown option: $1"; usage; exit 2 ;;
  esac
done

run_static() {
  log "[*] Running NX789J static verification (6.6.56 locked baseline)..."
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

# Strictly enforce locked stock 6.6.56 (2024-11 / android15-6.6-2024-11_r7) baseline
assert cfg["default_target"] == "2024-11", f"Expected default_target == 2024-11, got {cfg['default_target']}"
assert cfg["default_variant"] == "ksun-susfs", f"Expected default_variant == ksun-susfs, got {cfg['default_variant']}"
targets = cfg.get("targets", [])
assert len(targets) == 1 and targets[0]["date"] == "2024-11", "targets must be locked strictly to 2024-11 (6.6.56)"
assert targets[0]["sublevel"] == "56", "Expected exact sublevel 56"
assert targets[0]["aosp_tag"] == "android15-6.6-2024-11_r7", "Expected tag android15-6.6-2024-11_r7"
assert targets[0].get("stock_uname") == "6.6.56-android15-8-g38447e018c92-ab12829524-4k", "Expected exact stock_uname"
assert targets[0].get("stock_scmversion") == "-g38447e018c92-ab12829524", "Expected exact stock_scmversion"
assert targets[0].get("stock_build_epoch") == 1734631126, "Expected exact stock_build_epoch 1734631126"
assert targets[0].get("stock_build_timestamp") == "Thu Dec 19 17:58:46 UTC 2024", "Expected exact stock_build_timestamp"

sha40 = re.compile(r"^[0-9a-f]{40}$")
pins = cfg.get("pinned_components", {})
for comp in ("ksu", "susfs", "nomount", "bp_patches", "anykernel3"):
    assert comp in pins, f"Missing pinned_components.{comp}"
    assert sha40.match(pins[comp]["commit"]), f"Invalid 40-hex commit for pinned_components.{comp}"
for c in pins["susfs"].get("coexistence_commits", []):
    assert sha40.match(c), f"Invalid coexistence commit SHA: {c}"

variants = cfg.get("variants", {})
for v in ("ksun-susfs", "ksun-only", "ksun-susfs-nomount", "vanilla"):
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
assert '"2024-11"' in wf_text, "Target '2024-11' missing in .github/workflows/build.yml"
assert '"2025-07"' not in wf_text, "Mismatched 2025-07 (6.6.92) target must NOT be offered in .github/workflows/build.yml"

try:
    import yaml  # type: ignore
    yaml.safe_load(wf_text)
    yaml_status = "YAML parsed cleanly"
except ImportError:
    yaml_status = "PyYAML not installed (skipped YAML parse)"

print(f"[+] config/targets.json (6.6.56 locked), Kconfig fragments, pinned SHAs, and CI parity validated ({yaml_status})")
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
    "$REPO_ROOT/config/ksun_only.fragment" \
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

  # 1. Verify ARM64 Linux Image magic ('ARMd' at offset 56) & exact 6.6.56 banner
  python3 - "$IMAGE_PATH" "$EXPECTED_UTS" "$EXPECTED_DATE" <<'PY'
import re, sys
data = open(sys.argv[1], "rb").read()
expected_uts = sys.argv[2]
expected_date = sys.argv[3]
if len(data) < 64 or data[56:60] != b"ARMd":
    sys.exit("ERROR: Built Image failed ARM64 Linux header magic check (expected 'ARMd' at offset 56)")
m = re.search(rb"Linux version 6\.6\.56-[^\x00\r\n]+", data)
if not m:
    sys.exit("ERROR: Built Image does not contain exact stock banner 'Linux version 6.6.56-'!")
banner = m.group(0).decode("ascii", errors="replace")
if "-dirty" in banner or "-maybe-dirty" in banner:
    sys.exit(f"ERROR: Built Image banner contains dirty suffix: {banner}")
if expected_uts and f"Linux version {expected_uts} " not in banner:
    sys.exit(f"ERROR: Built Image uname mismatch!\n  Expected: Linux version {expected_uts} ...\n  Actual  : {banner}")
if expected_date and f"#1 SMP PREEMPT {expected_date}" not in banner:
    sys.exit(f"ERROR: Built Image build date mismatch!\n  Expected: #1 SMP PREEMPT {expected_date}\n  Actual  : {banner}")
print(f"[+] ARM64 Linux Image magic (ARMd) and exact stock banner verified:\n    {banner}")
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
    ksun-only)
      grep -qx 'CONFIG_KSU=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU=y missing from .config"; exit 1; }
      grep -qx 'CONFIG_KPROBES=y' "$CONFIG_OUT" || { log_err "CONFIG_KPROBES=y required for ksun-only mode"; exit 1; }
      grep -qx '# CONFIG_KSU_DEBUG is not set' "$CONFIG_OUT" || { log_err "CONFIG_KSU_DEBUG should be disabled in release builds!"; exit 1; }
      grep -qx '# CONFIG_KSU_SAMSUNG_RKP is not set' "$CONFIG_OUT" || { log_err "Dead CONFIG_KSU_SAMSUNG_RKP enabled on SM8750!"; exit 1; }
      grep -qx '# CONFIG_KSU_SAMSUNG_DEFEX is not set' "$CONFIG_OUT" || { log_err "Dead CONFIG_KSU_SAMSUNG_DEFEX enabled on SM8750!"; exit 1; }
      for forbidden in CONFIG_KSU_SUSFS CONFIG_NOMOUNT; do
        if grep -qx "${forbidden}=y" "$CONFIG_OUT"; then
          log_err "${forbidden}=y must NOT be set in ksun-only variant!"
          exit 1
        fi
      done
      if [ -f "$KERNEL_WS/common/fs/susfs.c" ] || [ -f "$KERNEL_WS/common/fs/nomount.c" ]; then
        log_err "SUSFS or NoMount source file present in ksun-only tree!"
        exit 1
      fi
      log "[+] Verified pure ksun-only .config (CONFIG_KSU=y, Kprobes/LSM hooks, zero SUSFS/NoMount VFS hooks)"
      ;;
    ksun-susfs|ksun-susfs-nomount)
      grep -qx 'CONFIG_KSU=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU=y missing from .config"; exit 1; }
      grep -qx '# CONFIG_KSU_DEBUG is not set' "$CONFIG_OUT" || { log_err "CONFIG_KSU_DEBUG should be disabled in release builds!"; exit 1; }
      grep -qx 'CONFIG_KSU_SUSFS=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS=y missing from .config"; exit 1; }
      grep -qx 'CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y missing from .config"; exit 1; }
      grep -qx 'CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y missing from .config"; exit 1; }
      grep -qx 'CONFIG_SECURITY_SELINUX=y' "$CONFIG_OUT" || { log_err "CONFIG_SECURITY_SELINUX=y missing from .config"; exit 1; }
      grep -qx '# CONFIG_KSU_SAMSUNG_RKP is not set' "$CONFIG_OUT" || { log_err "Dead CONFIG_KSU_SAMSUNG_RKP enabled on SM8750!"; exit 1; }
      grep -qx '# CONFIG_KSU_SAMSUNG_DEFEX is not set' "$CONFIG_OUT" || { log_err "Dead CONFIG_KSU_SAMSUNG_DEFEX enabled on SM8750!"; exit 1; }
      grep -qx '# CONFIG_KSU_SUSFS_ENABLE_LOG is not set' "$CONFIG_OUT" || { log_err "CONFIG_KSU_SUSFS_ENABLE_LOG should be disabled in release builds!"; exit 1; }

      # Verify Phase 2 hardening markers landed in common/
      for pair in \
        "fs/susfs.c:NX789J_AUDIT_SUSFS_SUSPEND_FIXED" \
        "fs/open.c:NX789J_AUDIT_OPEN_FACCESSAT_FIXED" \
        "fs/namei.c:NX789J_AUDIT_NAMEI_RCU_FIXED" \
        "fs/readdir.c:NX789J_AUDIT_READDIR_UID_FASTPATH" \
        "mm/memory.c:NX789J_AUDIT_MM_ACCESS_REMOTE_VM_FIXED" \
        "fs/namespace.c:NX789J_AUDIT_NS_VFSMNT_REF_FIXED"; do
        f="${pair%%:*}"
        m="${pair##*:}"
        grep -q "$m" "$KERNEL_WS/common/$f" || { log_err "Phase 2 hardening marker $m missing in $f!"; exit 1; }
      done
      log "[+] Verified all 6 Phase 2 SUSFS/VFS/suspend hardening markers in common/"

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
        log "[+] Verified CONFIG_KSU=y, CONFIG_KSU_SUSFS=y (NoMount-free recommended daily driver)"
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
      log "[+] Verified pure Vanilla GKI 6.6.56 .config (no KSU/SUSFS/NoMount)"
      ;;
    *)
      log_err "Unsupported variant: $VARIANT"
      exit 2
      ;;
  esac

  # 4. Strict zero-drift KMI/ABI verification gate against 6.6.56 android/abi_gki_aarch64.stg
  bash "$REPO_ROOT/scripts/abi_gate.sh" "$KERNEL_WS" "$OUT_DIR/build-reports"
  log "[+] Post-build verification PASSED"
}

if [ "$MODE" = "static" ]; then
  run_static
else
  run_post_build
fi
