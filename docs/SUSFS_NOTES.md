# SUSFS & NoMount Integration Notes (`android15-6.6`)

## Technical Overview

SUSFS (`simonpunk/susfs4ksu`, branch `gki-android15-6.6`, version `v2.4.0`), NoMount (`Bouteillepleine/NoMount-Suite`, hookless Prism VFS engine), and the companion zero-KMI-drift cloaks (`_hook`, `_pathhide`, `_ghost` from `Bouteillepleine/kernel_patches`) are integrated in the `ksun-susfs` variant (omitted entirely in `vanilla`).

### Integrated Components & Provenance
- **Upstream SUSFS:** `https://gitlab.com/simonpunk/susfs4ksu` (`gki-android15-6.6`, pinned commit `d04eb3aea3afe4e56863b5e6d4cdc25eca935e3e`)
- **Coexistence Commits:** `pershoot/susfs4ksu` `6387756d` (allow core build with optional features disabled) and `161c058f` (coexistence with KernelSU-Next toolkit)
- **NoMount Hookless Prism VFS:** `https://github.com/Bouteillepleine/NoMount-Suite` (pinned commit `1815a8cc434b1142020941fcdd78f0fcd9471036`, engine `v1.36.14`, `CONFIG_NOMOUNT=y`)
- **Kernel Cloaks & Reconciler:** `https://github.com/Bouteillepleine/kernel_patches` (pinned commit `51bf2d986a7ebe20004ad06ef9570de8861da533`) — applies `hookless` + `_hook` + `_pathhide` + `_ghost` first, then reconciles `50_add_susfs_in_gki-android15-6.6.patch` via `apply_susfs_kernel.sh` (asserting all 7 SUSFS guard sites), followed by deferred `ghost_statfs_susfs.patch`, `patches/equalise_setprocattr_pershoot.py`, and `patches/hide_nomount_kallsyms.py`.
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
  - `CONFIG_NOMOUNT=y` (note: `_pathhide`, `_ghost`, and `_hook` compile via `obj-y` with no extra Kconfig symbols)

### KMI Safety & Stability Notes
- `/proc/config.gz` is left completely authentic and unmodified so users and diagnostic tools can inspect the real running kernel configuration.
- Zero `include/` kernel structs are modified by NoMount, `_pathhide`, `_ghost`, or `_hook`, preserving 0-mismatch GKI KMI/ABI compatibility against `android/abi_gki_aarch64.stg`.
- `patches/harden_kernel.py` patches an upstream `fsnotify_mark` slab leak and error-path group cleanup in `fs/susfs.c`.
- `CONFIG_FANOTIFY` remains disabled per stock GKI 6.6 defconfig to preserve exact `struct user_namespace` and `struct fsnotify_group` ABI layouts.

## Responsible Use & Scope Boundaries

SUSFS is provided here strictly as an open-source kernel VFS/filesystem capability for root environment management, testing, and kernel engineering on user-owned hardware. This project does **not** include, support, or document configurations intended to bypass third-party application security, anti-cheat systems, banking protections, DRM, or platform device-integrity enforcement.
