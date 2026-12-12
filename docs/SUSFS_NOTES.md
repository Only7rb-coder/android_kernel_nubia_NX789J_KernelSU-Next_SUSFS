# SUSFS Integration Notes (`android15-6.6`)

## Technical Overview

SUSFS (`simonpunk/susfs4ksu`, branch `gki-android15-6.6`, version `v2.4.0`) is an optional kernel-space VFS and procfs management addon paired with KernelSU-Next (`pershoot/KernelSU-Next`, `dev-susfs`). In this repository it is integrated transparently and compiled only in the `ksun-susfs` variant (omitted entirely in the `vanilla` variant).

### Integrated Components & Provenance
- **Upstream SUSFS:** `https://gitlab.com/simonpunk/susfs4ksu` (`gki-android15-6.6`, pinned commit `d04eb3aea3afe4e56863b5e6d4cdc25eca935e3e`)
- **Coexistence Commits:** `pershoot/susfs4ksu` `6387756d` (allow core build with optional features disabled) and `161c058f` (coexistence with KernelSU-Next toolkit)
- **Kernel Patch:** `50_add_susfs_in_gki-android15-6.6.patch` applied cleanly with zero `.rej` files and verified against the zero-drift KMI/ABI gate.
- **Enabled Kconfig Options (`config/ksun_susfs.fragment`):**
  - `CONFIG_KSU_SUSFS=y`
  - `CONFIG_KSU_SUSFS_SUS_PATH=y`
  - `CONFIG_KSU_SUSFS_SUS_MOUNT=y`
  - `CONFIG_KSU_SUSFS_SUS_KSTAT=y`
  - `CONFIG_KSU_SUSFS_SPOOF_UNAME=y`
  - `CONFIG_KSU_SUSFS_ENABLE_LOG=y`
  - `CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y`
  - `CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y`
  - `CONFIG_KSU_SUSFS_OPEN_REDIRECT=y`
  - `CONFIG_KSU_SUSFS_SUS_MAP=y`
  - `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y`

### KMI Safety & Stability Notes
- `/proc/config.gz` is left completely authentic and unmodified so users and diagnostic tools can inspect the real running kernel configuration.
- `patches/harden_kernel.py` patches an upstream `fsnotify_mark` slab leak and error-path group cleanup in `fs/susfs.c`.
- `CONFIG_FANOTIFY` remains disabled per stock GKI 6.6 defconfig to preserve exact `struct user_namespace` and `struct fsnotify_group` ABI layouts.

## Responsible Use & Scope Boundaries

SUSFS is provided here strictly as an open-source kernel VFS/filesystem capability for root environment management, testing, and kernel engineering on user-owned hardware. This project does **not** include, support, or document configurations intended to bypass third-party application security, anti-cheat systems, banking protections, DRM, or platform device-integrity enforcement.
