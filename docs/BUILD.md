# Building the NX789J GKI 6.6 Kernel

## Local Build Prerequisites

- Linux `x86_64` host (Ubuntu 22.04 / 24.04 recommended)
- 16 GB RAM (or 8 GB RAM + 16 GB swap for ThinLTO link)
- ~60 GB free disk space for AOSP `common-android15-6.6-*` sync + Bazel cache
- Host packages:

```bash
sudo apt-get update
sudo apt-get install -y bc bison build-essential ccache curl flex git jq libelf-dev libssl-dev lz4 perl python3 zip
```

## Build Commands

```bash
# Static check only (no AOSP download)
./scripts/verify.sh --static

# Default RedMagicOS 11 (Android 16) stock baseline: 6.6.92 (android15-6.6-2025-07_r10)
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant ksun-susfs

# RedMagicOS 10 (Android 15) stock baseline: 6.6.56 (android15-6.6-2024-11_r7)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs

# Vanilla GKI control build (no KernelSU-Next / no SUSFS)
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant vanilla

# Incremental rebuild reusing existing ./work
./scripts/build.sh --device NX789J --patch-level 2025-07 --skip-sync
```

## Build Outputs (`./dist/`)

- `AK3_NX789J_Android15_<ver>_<variant>.zip` — Slot-aware AnyKernel3 flashable archive
- `Image_NX789J_<ver>_<variant>.gz` — Gzip-compressed ARM64 kernel image
- `boot_NX789J_Android15_<ver>_<variant>.img` — Pure GKI Header v4 `boot.img` with AVB hash footer (96 MiB)
- `build-reports/abi-gate.txt` — KMI/ABI symbol CRC verification report
- `built.config` — Final resolved Kleaf `.config`
- `build_metadata.env` — Pinned commit SHAs, kernel banner, and version metadata
- `SHA256SUMS.txt` — Verified SHA-256 checksums for all packaged artifacts

## GitHub Actions CI/CD

Workflow `.github/workflows/build.yml` runs on pushes to `main`, `v*` tags, and manual `workflow_dispatch`. Manual triggers allow selecting `os_patch_level`, `variant` (`ksun-susfs`, `vanilla`, `both`), `ksu_uapi_version`, commit overrides, and automated GitHub Pre-release publishing.
