#!/usr/bin/env bash
# Strict zero-drift GKI KMI / ABI verification gate for Nubia RedMagic 10 Pro (NX789J) android15-6.6 builds.
# Compares every defined exported symbol CRC in Module.symvers against the in-tree stock
# android/abi_gki_aarch64.stg (or abi.stg) and verifies Kleaf's KMI symbol list check.
# Fails hard on:
#   - Missing Module.symvers or missing in-tree .stg definition
#   - Symbol count below minimum KMI sanity floor (prevents silent 0-symbol false passes)
#   - Duplicate symbol definitions with conflicting CRCs
#   - Any missing stock KMI symbol (missing > 0)
#   - Any CRC mismatch (drifted > 0)
#   - Any Kleaf KMI symbol list violation
set -euo pipefail

log() { printf '[%s] %s\n' "$(date -u '+%H:%M:%S UTC')" "$*"; }

KERNEL_WS="${1:?usage: abi_gate.sh <kernel_workspace> <report_dir> [--unsafe-skip-missing-stg]}"
REPORT_DIR="${2:?usage: abi_gate.sh <kernel_workspace> <report_dir> [--unsafe-skip-missing-stg]}"
EXTRA_FLAG="${3:-}"
MIN_STOCK_SYMBOLS="${ABI_GATE_MIN_SYMBOLS:-5000}"

mkdir -p "$REPORT_DIR"

SYMVERS="$KERNEL_WS/bazel-bin/common/kernel_aarch64/Module.symvers"
if [ ! -s "$SYMVERS" ]; then
  SYMVERS="$(find -L "$KERNEL_WS/bazel-bin" -maxdepth 5 -name Module.symvers -type f -size +0 2>/dev/null | head -n1 || true)"
fi
if [ -z "${SYMVERS:-}" ] || [ ! -s "$SYMVERS" ]; then
  log "ERROR: Module.symvers not found under $KERNEL_WS/bazel-bin — cannot verify KMI ABI." >&2
  exit 1
fi

# Resolve canonical ARM64 GKI .stg file first, then fall back cleanly
STG=""
for cand in \
  "$KERNEL_WS/common/android/abi_gki_aarch64.stg" \
  "$KERNEL_WS/common/gki/aarch64/abi.stg"; do
  if [ -s "$cand" ]; then
    STG="$cand"
    break
  fi
done
if [ -z "$STG" ]; then
  for pat in '*/gki/aarch64/abi.stg' 'abi_gki_aarch64.stg' 'abi.stg'; do
    STG="$(find -L "$KERNEL_WS/common" -maxdepth 6 \( -path "$pat" -o -name "$pat" \) \
      ! -path '*microdroid*' ! -path '*x86*' ! -path '*riscv*' \
      -type f -size +0 2>/dev/null | head -n1 || true)"
    [ -n "$STG" ] && break
  done
fi

if [ -z "$STG" ]; then
  if [ "$EXTRA_FLAG" = "--unsafe-skip-missing-stg" ]; then
    log "WARNING: No in-tree .stg ABI definition found under $KERNEL_WS/common; skipping CRC diff (--unsafe-skip-missing-stg)." >&2
    {
      echo "NX789J GKI 6.6 ABI Gate Report"
      echo "=============================="
      echo "Status         : UNVERIFIED (no .stg in tree; --unsafe-skip-missing-stg)"
    } > "$REPORT_DIR/abi-gate.txt"
    printf '{"status":"UNVERIFIED","reason":"missing_stg"}\n' > "$REPORT_DIR/abi-gate.json"
    exit 0
  fi
  log "ERROR: No in-tree .stg ABI definition found under $KERNEL_WS/common — refusing to ship unverified KMI." >&2
  exit 1
fi

log "[*] ABI gate: symvers=$SYMVERS"
log "[*] ABI gate: stock=$STG"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Parse built Module.symvers and stock .stg in Python with strict validation:
#  - enforces is_defined: true on .stg elf_symbol entries
#  - validates hex CRCs
#  - detects duplicate symbols with conflicting CRCs in either file
#  - enforces minimum KMI symbol floor to eliminate 0-symbol false-positive passes
python3 - "$SYMVERS" "$STG" "$REPORT_DIR" "$MIN_STOCK_SYMBOLS" <<'PY'
import json
import re
import sys
from pathlib import Path

symvers_path = Path(sys.argv[1])
stg_path = Path(sys.argv[2])
report_dir = Path(sys.argv[3])
min_stock = int(sys.argv[4])

HEX_RE = re.compile(r"^0x[0-9a-fA-F]+$")


def parse_symvers(path: Path):
    syms = {}
    conflicts = []
    for lineno, raw in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        line = raw.strip()
        if not line:
            continue
        parts = line.split("\t")
        if len(parts) < 2:
            parts = line.split()
        if len(parts) < 2 or not HEX_RE.match(parts[0]):
            continue
        crc = f"0x{int(parts[0], 16):08x}"
        name = parts[1]
        prev = syms.get(name)
        if prev is not None and prev != crc:
            conflicts.append((name, prev, crc, lineno))
        syms[name] = crc
    return syms, conflicts


def parse_stg(path: Path):
    syms = {}
    conflicts = []
    insym = False
    name = ""
    crc = ""
    is_defined = None
    name_re = re.compile(r'^\s*name:\s*"([^"]+)"')
    crc_re = re.compile(r'^\s*crc:\s*(0x[0-9a-fA-F]+)')
    def_re = re.compile(r'^\s*is_defined:\s*(true|false)')

    with path.open("r", encoding="utf-8", errors="replace") as fh:
        for lineno, raw in enumerate(fh, 1):
            if raw.startswith("elf_symbol {"):
                insym = True
                name = ""
                crc = ""
                is_defined = None
                continue
            if not insym:
                continue
            if raw.startswith("}"):
                # Only compare defined exported symbols with a CRC.
                # (Older .stg files omit is_defined when true; explicit false is undefined.)
                if name and crc and is_defined is not False:
                    norm_crc = f"0x{int(crc, 16):08x}"
                    prev = syms.get(name)
                    if prev is not None and prev != norm_crc:
                        conflicts.append((name, prev, norm_crc, lineno))
                    syms[name] = norm_crc
                insym = False
                continue
            m = name_re.match(raw)
            if m:
                name = m.group(1)
                continue
            m = crc_re.match(raw)
            if m:
                crc = m.group(1)
                continue
            m = def_re.match(raw)
            if m:
                is_defined = (m.group(1) == "true")
                continue
    return syms, conflicts


ours, ours_conflicts = parse_symvers(symvers_path)
stock, stock_conflicts = parse_stg(stg_path)

stock_count = len(stock)
ours_count = len(ours)

missing = sorted(set(stock.keys()) - set(ours.keys()))
common = sorted(set(stock.keys()) & set(ours.keys()))
drifted = [(sym, ours[sym], stock[sym]) for sym in common if ours[sym] != stock[sym]]

errors = []
if stock_count < min_stock:
    errors.append(
        f"Stock .stg parsed only {stock_count} defined symbols (minimum floor: {min_stock}); "
        f"refusing false-positive pass"
    )
if ours_count < min_stock:
    errors.append(
        f"Built Module.symvers parsed only {ours_count} symbols (minimum floor: {min_stock}); "
        f"refusing false-positive pass"
    )
if ours_conflicts:
    errors.append(f"{len(ours_conflicts)} duplicate conflicting symbol CRC(s) in Module.symvers")
if stock_conflicts:
    errors.append(f"{len(stock_conflicts)} duplicate conflicting symbol CRC(s) in stock .stg")
if len(common) != stock_count and not missing:
    errors.append(f"Compared symbol count ({len(common)}) != stock symbol count ({stock_count})")
if missing:
    errors.append(f"{len(missing)} missing stock KMI symbol(s)")
if drifted:
    errors.append(f"{len(drifted)} CRC mismatch(es)")

status = "PASSED" if not errors else "FAILED"

lines = [
    "NX789J GKI 6.6 ABI Gate Report",
    "==============================",
    f"Status         : {status}",
    f"Stock ABI file : {stg_path}",
    f"Built symvers  : {symvers_path}",
    f"Stock symbols  : {stock_count}",
    f"Built symbols  : {ours_count}",
    f"Symbols checked: {len(common)}",
    f"Missing symbols: {len(missing)}",
    f"CRC mismatches : {len(drifted)}",
    f"CRC conflicts  : ours={len(ours_conflicts)}, stock={len(stock_conflicts)}",
]

if ours_conflicts:
    lines.append("")
    lines.append("Conflicting duplicate CRCs in built Module.symvers (first 25):")
    for sym, c1, c2, ln in ours_conflicts[:25]:
        lines.append(f"  {sym:<48s} {c1} vs {c2} (line {ln})")

if stock_conflicts:
    lines.append("")
    lines.append("Conflicting duplicate CRCs in stock .stg (first 25):")
    for sym, c1, c2, ln in stock_conflicts[:25]:
        lines.append(f"  {sym:<48s} {c1} vs {c2} (line {ln})")

if missing:
    lines.append("")
    lines.append("Missing stock KMI symbols (first 50):")
    for sym in missing[:50]:
        lines.append(f"  {sym}")

if drifted:
    lines.append("")
    lines.append("Drifting symbols (first 100):")
    for sym, o_crc, s_crc in drifted[:100]:
        lines.append(f"  {sym:<48s} ours={o_crc} stock={s_crc}")

if errors:
    lines.append("")
    lines.append("Failure reasons:")
    for e in errors:
        lines.append(f"  - {e}")

report_txt = report_dir / "abi-gate.txt"
report_json = report_dir / "abi-gate.json"
report_txt.write_text("\n".join(lines) + "\n", encoding="utf-8")
report_json.write_text(
    json.dumps(
        {
            "status": status,
            "stock_abi_file": str(stg_path),
            "built_symvers": str(symvers_path),
            "stock_symbols": stock_count,
            "built_symbols": ours_count,
            "symbols_checked": len(common),
            "missing_symbols": len(missing),
            "crc_mismatches": len(drifted),
            "ours_conflicts": len(ours_conflicts),
            "stock_conflicts": len(stock_conflicts),
            "missing_sample": missing[:50],
            "drifted_sample": [
                {"symbol": s, "ours": o, "stock": st} for s, o, st in drifted[:100]
            ],
            "errors": errors,
        },
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

print(report_txt.read_text(encoding="utf-8"), end="")

if errors:
    sys.stderr.write("ERROR: ABI gate FAILED: " + "; ".join(errors) + "\n")
    raise SystemExit(1)
PY

VIOL="$(find -L "$KERNEL_WS/bazel-bin" -maxdepth 6 -name 'kernel_aarch64_kmi_symbol_list_violations_checked' -type f 2>/dev/null | head -n1 || true)"
if [ -n "$VIOL" ]; then
  if [ -s "$VIOL" ]; then
    {
      echo "KMI violations : FAILED"
      echo ""
      echo "KMI symbol list violations:"
      sed 's/^/  /' "$VIOL"
    } >> "$REPORT_DIR/abi-gate.txt"
    sed -i 's/^Status         : PASSED$/Status         : FAILED/' "$REPORT_DIR/abi-gate.txt"
    log "ERROR: KMI symbol list violations detected in $VIOL:" >&2
    cat "$VIOL" >&2
    exit 1
  fi
  echo "KMI violations : 0" >> "$REPORT_DIR/abi-gate.txt"
  log "[+] KMI symbol list check: 0 violations"
else
  echo "KMI violations : not-generated (not enabled by Kleaf target)" >> "$REPORT_DIR/abi-gate.txt"
  log "[*] KMI symbol list violation file not generated by Kleaf target (STG CRC gate passed)"
fi

log "[+] ABI gate PASSED (zero CRC mismatches, zero missing KMI symbols)"
