# NX789J (`android15-6.6`) Patch & Compatibility Helpers

All scripts in this directory are deterministic, idempotent, and fail loudly on unexpected upstream drift. Every script documents its exact technical purpose and upstream provenance.

| Script | Purpose | Provenance |
|---|---|---|
| `append_fragment.py` | Merges Kconfig fragments cleanly into the Kleaf defconfig fragment and prunes undeclared symbols. | Adapted from `WildKernels/GKI_KernelSU_SUSFS` |
| `verify_fragment.py` | Verifies every requested Kconfig option in the fragment survived Kleaf's `olddefconfig` resolution. | Adapted from `WildKernels/GKI_KernelSU_SUSFS` |
| `susfs_guard_priority_helpers.py` | Wraps `susfs_switch_to_ksu_domain()` and `susfs_restore_creds()` under `#ifdef CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER` to avoid `-Werror=unused-function`. | Adapted from `WildKernels/GKI_KernelSU_SUSFS` |
| `susfs_restore_context.py` | Restores `#include <trace/hooks/*.h>` patch context lines dropped by newer GKI sublevels before applying `50_add_susfs_in_gki-android15-6.6.patch`. | Adapted from `WildKernels/GKI_KernelSU_SUSFS` |
| `susfs_fake_66_smaps.py` | Braces the `show_smaps_rollup()` Case 4 block on `6.6.x` sublevels `<= 30` so SUSFS hunk context matches cleanly. | Adapted from `WildKernels/GKI_KernelSU_SUSFS` |
| `susfs_fdinfo_fanotify_arity.py` | Aligns `fanotify_fdinfo()` callback signature with the 3-argument `show_fdinfo()` hook when present. | Adapted from `WildKernels/GKI_KernelSU_SUSFS` |
| `fix_selinux_hide.py` | Fixes Clang `-Wpointer-bool-conversion` and external linkage in `selinux_hide.c` under GKI `CONFIG_WERROR=y`. | NX789J / GKI Clang 18/19 compatibility |
| `harden_kernel.py` | Fixes `fsnotify_mark` slab leak & error-path group cleanup in `fs/susfs.c`, plus `uts_sem` locking race and negative-fd close guard in KernelSU-Next `supercall.c`. | Source audit safety fix |
| `equalise_setprocattr_pershoot.py` | Equalises `/proc/self/attr/current` error/empty parse timing in `pershoot/KernelSU-Next` (`__security_context_to_sid_with_policy`) and SUSFS `v2.4.0` `susfs_selinux_setprocattr()` in `security/selinux/hooks.c`. | Adapted from `Bouteillepleine/kernel_patches` `_hook` |
| `hide_nomount_kallsyms.py` | Extends `scripts/kallsyms.c` (`ksu_susfs_symbol_hide`) to strip NoMount, `_pathhide`, `_ghost`, and `_hook` symbols from `/proc/kallsyms` without touching KMI/ABI exports. | NX789J / SUSFS kallsyms extension |
