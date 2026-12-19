# Building the NX789J GKI 6.6 Kernel

## Local Build Prerequisites

- Linux `x86_64` host (Ubuntu 22.04 / 24.04 recommended)
- 16 GB RAM (or 8 GB RAM + 16 GB swap for Clang ThinLTO linking)
- ~60 GB free disk space for AOSP `common-android15-6.6-*` sync + Bazel cache
- Host packages:

```bash
sudo apt-get update
sudo apt-get install -y bc bison build-essential ccache curl file flex git jq libelf-dev libssl-dev lz4 perl python3 zip
```

## Build Commands

```bash
# Static check only (no AOSP download — validates targets.json, pins, fragments, CI parity, shell/Python syntax, ARM64 tools)
./scripts/verify.sh --static

# Default build: RedMagicOS 11 (6.6.92 / 2025-07_r10) with KernelSU-Next + SUSFS + NoMount + Cloaks
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant ksun-susfs-nomount

# NoMount-free build: RedMagicOS 11 (6.6.92) with KernelSU-Next + SUSFS only
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant ksun-susfs

# RedMagicOS 10 (Android 15) stock baseline: 6.6.56 (android15-6.6-2024-11_r7)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs-nomount

# Pure Vanilla GKI control build (no KernelSU-Next / no SUSFS / no NoMount)
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant vanilla

# Build with KernelSU-Next dev UAPI v7 (for newer dev Manager APKs)
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant ksun-susfs-nomount --ksu-uapi-version 7

# Disable optional 6.6 CVE backports if troubleshooting a specific patch
./scripts/build.sh --device NX789J --patch-level 2025-07 --cve-backports false

# Incremental rebuild reusing already-synced ./work
./scripts/build.sh --device NX789J --patch-level 2025-07 --skip-sync
```

## Build Outputs (`./dist/`)

- `AK3_NX789J_Android15_<ver>_<SUFFIX>.zip` — Slot-aware AnyKernel3 flashable archive (`KSUN_SUSFS_NOMOUNT`, `KSUN_SUSFS`, or `Vanilla`)
- `Image_NX789J_<ver>_<SUFFIX>.gz` — Gzip-compressed ARM64 kernel image
- `boot_NX789J_Android15_<ver>_<SUFFIX>.img` — Pure GKI Header v4 `boot.img` with AVB hash footer (exact 96 MiB = `100663296` bytes)
- `build-reports/abi-gate.txt` & `build-reports/abi-gate.json` — Strict zero-drift KMI/ABI verification report
- `built.config` — Final resolved Kleaf `.config`
- `build_metadata.env` — Pinned commit SHAs, kernel banner, applied CVE count, and version metadata
- `SHA256SUMS.txt` — Verified SHA-256 checksums for all packaged artifacts

## GitHub Actions CI/CD

Workflow `.github/workflows/build.yml` runs:
- **On `pull_request` to `main`:** Fast static verification (`./scripts/verify.sh --static`) without compiling.
- **On `push` to `main`:** Builds default `2025-07` (`6.6.92`) / `ksun-susfs-nomount`.
- **On `v*` tag push:** Automatically builds a 2x2 release matrix covering BOTH stock baselines (`2025-07` + `2024-11`) in BOTH `ksun-susfs-nomount` and `ksun-susfs`, re-verifies every `abi-gate.txt` before publishing, and creates a GitHub Pre-release.
- **On `workflow_dispatch`:** Selectable `os_patch_level` (including `both-stock`), `variant` (`ksun-susfs-nomount`, `ksun-susfs`, `vanilla`, `all-ksun`, `all`), `ksu_uapi_version` (`5`, `6`, `7`, `upstream`), `cve_backports`, and per-component commit overrides.
