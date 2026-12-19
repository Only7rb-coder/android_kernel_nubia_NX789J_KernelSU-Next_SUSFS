# SUSFS & NoMount Integration Notes (`android15-6.6`)

## Technical Overview

This repository provides two rooted build variants and one clean control variant:

- **`ksun-susfs-nomount` (default):** Integrates KernelSU-Next + SUSFS `v2.4.0` (`simonpunk/susfs4ksu`, `gki-android15-6.6`) + NoMount hookless Prism VFS (`Bouteillepleine/NoMount-Suite`, `CONFIG_NOMOUNT=y`) + companion zero-KMI-drift cloaks (`_hook`, `_pathhide`, `_ghost` from `Bouteillepleine/kernel_patches`).
- **`ksun-susfs`:** Integrates KernelSU-Next + SUSFS `v2.4.0` **without** NoMount or `_pathhide`/`_ghost` cloaks (for users preferring a smaller VFS patch footprint).
- **`vanilla`:** Pure AOSP GKI 6.6 control build with none of the above.

### Audited Component Provenance (`config/targets.json`, 2026-12-19)

- **Upstream SUSFS:** `https://gitlab.com/simonpunk/susfs4ksu` (`gki-android15-6.6`, commit `5391c3b97e52e2b3554893cec6ee57f9f921dd61`, `v2.4.0`)
- **Coexistence Commits:** `pershoot/susfs4ksu` `6387756d` (allow core build with optional features disabled) and `161c058f` (coexistence with KernelSU-Next toolkit)
- **NoMount Hookless Prism VFS (`ksun-susfs-nomount` only):** `https://github.com/Bouteillepleine/NoMount-Suite` (tag `v1.3.222`, commit `903d84f8428ea13c15426a49c6c4a4bff13eb7a7`, hookless engine `v1.36.14`, `config/nomount.fragment`)
- **Reconciler & Cloaks:** `https://github.com/Bouteillepleine/kernel_patches` (commit `325ec1a70eca971a9d48cff97c07e46d1296450e`) — applies `apply_susfs_kernel.sh` (dropping conflicting `selinuxfs.c` hunks owned by `pershoot/KernelSU-Next` and asserting all 7 SUSFS guard sites), plus optional NoMount/cloak reconciliation and `patches/equalise_setprocattr_pershoot.py`.

### Kconfig Options (`config/ksun_susfs.fragment` + `config/nomount.fragment`)

- `CONFIG_KSU=y` and `# CONFIG_KSU_DEBUG is not set`
- `CONFIG_KSU_SUSFS=y`
- `CONFIG_KSU_SUSFS_SUS_PATH=y`
- `CONFIG_KSU_SUSFS_SUS_MOUNT=y`
- `CONFIG_KSU_SUSFS_SUS_KSTAT=y`
- `CONFIG_KSU_SUSFS_SPOOF_UNAME=y`
- `# CONFIG_KSU_SUSFS_ENABLE_LOG is not set` *(release logging intentionally silenced to avoid kernel ring-buffer noise)*
- `CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y` *(extended by `patches/hide_nomount_kallsyms.py` v2)*
- `CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y`
- `CONFIG_KSU_SUSFS_OPEN_REDIRECT=y`
- `CONFIG_KSU_SUSFS_SUS_MAP=y`
- `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y` *(verified strictly without `# nocheck`)*
- `# CONFIG_KSU_SAMSUNG_{DEFEX,KDP,RKP,NO_PATCH_TEXT} is not set` *(disabled on Qualcomm SM8750)*
- `CONFIG_NOMOUNT=y` *(in `config/nomount.fragment`, layered only on `ksun-susfs-nomount`)*

### KMI Safety, Memory Safety & Stability Notes

- **Zero Struct Drift:** No `include/` kernel ABI structs are modified by SUSFS, NoMount, `_pathhide`, `_ghost`, `_hook`, or `patches/harden_kernel.py`. `CONFIG_FANOTIFY` remains disabled per stock GKI 6.6 defconfig to preserve exact `struct user_namespace` and `struct fsnotify_group` ABI layouts.
- **Authentic `/proc/config.gz`:** Kernel configuration reporting is left unmodified so users and diagnostic tools can inspect the real running `.config`.
- **Hardening Fixes (`patches/harden_kernel.py`):**
  - Version-aware `fsnotify_mark` slab-leak fix and error-path group cleanup in `fs/susfs.c` (handles both `susfs_fsnotify_group` / `susfs_watch_dir_data_media_0` and legacy `g` / `g_watch`).
  - Paired `smp_store_release` / `smp_load_acquire` + NULL guard for `fake_cmdline_or_bootconfig`, `down_read(&uts_sem)` snapshots in `susfs_set_uname()`, AVD rule cap (4096) with `GFP_KERNEL`, and ~744 KiB `.bss` hash-table reduction.
  - Lockless RCU rule snapshots in `fs/pathhide.c` and `fs/proc/ghost.c`, and lock-safe Android seccomp filter preservation in KernelSU-Next.
- **Extended `/proc/kallsyms` Filtering (`patches/hide_nomount_kallsyms.py` v2):** Strips NoMount, `pathhide.c` (`ph_*`), `ghost.c` (`gh_rule_*`), `_hook`, and NX789J hardening helpers (`susfs_avd_rule_count`, `susfs_bootconfig_mutex`, `susfs_free_mark`, `selinux_mask_dirty_edges`) from the embedded kallsyms table while leaving `Module.symvers` KMI exports untouched.

## Responsible Use & Scope Boundaries

SUSFS and NoMount are provided strictly as open-source Linux VFS and root-environment management subsystems for kernel engineering, debugging, and testing on user-owned hardware. This repository does **not** include, support, or document workflows intended to bypass third-party application security, anti-cheat systems, banking protections, DRM, or platform device-integrity enforcement.
