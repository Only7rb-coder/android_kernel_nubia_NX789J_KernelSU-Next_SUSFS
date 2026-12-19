# Building the NX789J GKI `6.6.56` Kernel

> **Baseline Lock:** This repository is strictly locked to **`2024-11` (`6.6.56`, AOSP `android15-6.6-2024-11_r7`)** to match stock RedMagicOS 10 `vendor_boot` / `vendor_dlkm` modules and eliminate screen-off/suspend restarts. `scripts/build.sh` and `scripts/setup.sh` hard-reject any other `--patch-level`.

## Local Build Prerequisites

- Linux `x86_64` host (Ubuntu 22.04 / 24.04 recommended)
- 16 GB RAM (or 8 GB RAM + 16 GB swap for Clang ThinLTO linking)
- ~60 GB free disk space for AOSP `common-android15-6.6-2024-11` sync + Bazel cache
- Host packages:

```bash
sudo apt-get update
sudo apt-get install -y bc bison build-essential ccache curl file flex git jq libelf-dev libssl-dev lz4 perl python3 zip
```

## Exact Build Commands (`6.6.56` / `2024-11`)

```bash
# 1. Static check only (no AOSP download — validates 6.6.56 lock, targets.json, fragments, CI parity, syntax, ARM64 tools)
./scripts/verify.sh --static

# 2. Recommended daily driver: 6.6.56 + KernelSU-Next + Hardened SUSFS (no NoMount)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs

# 3. Most stable rooted build: 6.6.56 + KernelSU-Next only (no SUSFS VFS hooks, no NoMount)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-only

# 4. Pure Vanilla 6.6.56 GKI control build (no KernelSU-Next / no SUSFS / no NoMount)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant vanilla

# 5. Optional / experimental build with NoMount + cloaks (OFF by default)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs-nomount

# 6. Build with KernelSU-Next dev UAPI v7 (for newer dev Manager APKs)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs --ksu-uapi-version 7

# 7. Disable optional 6.6 CVE backports if troubleshooting a specific patch
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs --cve-backports false

# 8. Incremental rebuild reusing already-synced ./work
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs --skip-sync
```

## Build Outputs (`./dist/`)

- `AK3_NX789J_Android15_6.6.56_<SUFFIX>.zip` — Slot-aware AnyKernel3 flashable archive (`KSUN_SUSFS`, `KSUN_ONLY`, `KSUN_SUSFS_NOMOUNT`, or `Vanilla`)
- `Image_NX789J_6.6.56_<SUFFIX>.gz` — Gzip-compressed ARM64 kernel image
- `boot_NX789J_Android15_6.6.56_<SUFFIX>.img` — Pure GKI Header v4 `boot.img` with AVB hash footer (`os_version=15`, exact 96 MiB = `100663296` bytes)
- `build-reports/abi-gate.txt` & `build-reports/abi-gate.json` — Strict zero-drift KMI/ABI verification report against `6.6.56` `android/abi_gki_aarch64.stg`
- `built.config` — Final resolved Kleaf `.config`
- `build_metadata.env` — Pinned commit SHAs, kernel banner, applied CVE count, and version metadata
- `SHA256SUMS.txt` — Verified SHA-256 checksums for all packaged artifacts

## GitHub Actions CI/CD

Workflow `.github/workflows/build.yml` runs strictly on `2024-11` (`6.6.56`):
- **On `pull_request` to `main`:** Fast static verification (`./scripts/verify.sh --static`).
- **On `push` to `main`:** Automatically builds and zero-drift ABI-verifies **both** stable variants: `ksun-susfs` (recommended daily driver) and `ksun-only` (most stable).
- **On `v*` tag push:** Builds both `ksun-susfs` and `ksun-only` on `2024-11` (`6.6.56`), re-verifies every `abi-gate.txt` (`Status : PASSED`, `Missing symbols: 0`, `CRC mismatches : 0`) before publishing, and creates a GitHub Pre-release.
- **On `workflow_dispatch`:** Selectable `variant` (`ksun-susfs`, `ksun-only`, `stable-both`, `vanilla`, `ksun-susfs-nomount`, or `all`), `ksu_uapi_version` (`5`, `6`, `7`, `upstream`), `cve_backports`, and per-component commit overrides.
