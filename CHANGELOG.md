# Changelog

All notable changes to `android_kernel_nubia_NX789J_KernelSU-Next_SUSFS` are documented here.

## [v0.5.0-rc.1] - 2026-12-19 (Locked `6.6.56` Baseline & Screen-Off / Suspend Stability Overhaul)

### Locked Stock Baseline (`android15-6.6-2024-11_r7` / Exact `6.6.56`)
- **Hard-locked `config/targets.json`, `scripts/setup.sh`, `scripts/build.sh`, `scripts/package.sh`, `scripts/verify.sh`, and `.github/workflows/build.yml` to `2024-11` (`6.6.56-android15-8-g38447e018c92-ab12829524-4k`, AOSP `android15-6.6-2024-11_r7`, commit `38447e018c92f6ae182067a02a6954fa92b33a73`, AVB OS `15`).**
- Removed `2025-07` (`6.6.92`) and newer quarterly targets to prevent vendor-module behavioral drift against stock RedMagicOS 10 `6.6.56` `vendor_boot` / `vendor_dlkm` drivers during display power-down and `s2idle` deep sleep.
- Added exact `6.6.56` kernel version assertions in `scripts/build.sh` and `scripts/verify.sh` (hard-fails if synced `Makefile` != `6.6.56`).

### Clean Variants & Optional NoMount
- **Default variant changed to `ksun-susfs` (recommended daily driver):** KernelSU-Next + Phase 2 hardened SUSFS `v2.4.0`, **without** NoMount/`_pathhide`/`_ghost`/`_hook`.
- **Added `ksun-only` (most stable rooted variant):** New `config/ksun_only.fragment` (`CONFIG_KSU=y`, `# CONFIG_KSU_SUSFS is not set`, `# CONFIG_KSU_DEBUG is not set`, Samsung KDP/RKP/DEFEX disabled) — zero SUSFS VFS hooks, zero NoMount.
- **NoMount made strictly opt-in (`--variant ksun-susfs-nomount`):** Disabled by default in local builds, CI pushes, and tagged releases.
- Scoped `patches/equalise_setprocattr_pershoot.py` to opt-in NoMount/`_hook` builds so `ksun-susfs` and `ksun-only` never run synthetic `prepare_creds()`/`abort_creds()` cycles inside `setprocattr`.

### Screen-Off, Suspend, VFS, RCU & Memory-Safety Hardening (`patches/harden_kernel.py` + `scripts/build.sh`)
- **Power Management (`s2idle`):** Applied `common/avoid_extra_s2idle_wake_attempts.patch` (Sultan Alsawaf) from `Bouteillepleine/kernel_patches` across all variants.
- **Freezable Workqueues & Passive fsnotify (`fs/susfs.c`, `setuid_hook.c`, `dispatch.c`):**
  - Switched `susfs_extra_works` (`kern_path()` on FUSE `/sdcard`) from non-freezable `system_wq` to `system_freezable_wq` in `kernel/hook/setuid_hook.c` and `kernel/supercall/dispatch.c`.
  - Switched `sdcard_cleanup_dwork` (`static_branch_disable()` -> `cpus_read_lock()`/`stop_machine()`) from non-freezable `system_unbound_wq` to `system_freezable_wq`.
  - Switched `susfs_watch_dir_data_media_0` from synchronous `FS_OPEN_PERM` to passive `FS_OPEN`.
  - Replaced 4x blocking `synchronize_rcu()` + unguarded `kfree_rcu(old_bitmap, rcu)` with `if (old_bitmap) kfree_rcu(old_bitmap, rcu)`.
  - Added `!inode || !inode->i_mapping || !inode->i_sb` NULL guard in `susfs_is_inode_sus_path()` and `list_empty(&LH_SUS_PATH_LOOP) || !ksu_cred` fast-path in `susfs_run_sus_path_loop()`.
- **SUSFS VFS / RCU / Refcount / Memory-Safety Fixes:**
  - `fs/open.c::do_faccessat()`: Fixed `IS_ERR(fname)` missing check before `ksu_handle_faccessat()`, `filename_lookup()`, and `putname(fname)` (eliminates `putname(ERR_PTR)` panic).
  - `fs/namei.c::lookup_fast()` & `do_tmpfile`/`do_o_path`/`path_openat`: Removed illegal `d_lookup_done(dentry)` inside `rcu_read_lock()` (`LOOKUP_RCU`), replaced double `dentry->d_inode` deref with single `READ_ONCE(dentry->d_inode)`, and guarded `OPEN_REDIRECT` `dentry`/`d_inode` pointers.
  - `fs/readdir.c` (all 5 `filldir*` callbacks): Added `susfs_is_current_proc_umounted_app()` (UID `>= 10000`) fast-path before `ilookup()`/`iput()` so root/system/vendor/display/power HALs never trigger `inode_hash_lock` contention or synchronous `evict_inode()` inside `readdir`.
  - `mm/memory.c::__access_remote_vm()`: Moved `vma` check after `get_user_page_vma_remote()` and released page via `put_page(page)` before breaking out.
  - `fs/namespace.c::susfs_get_non_sus_vfsmnt_from_vfsmnt()`: Balanced `mntget()`/`dget()` on error fallback so `fs/statfs.c`'s `dput()`/`mntput()` cannot underflow refcounts.
  - `security/selinux/hooks.c::susfs_selinux_inode_setxattr()`: Guarded `size > 0` before `str[size - 1]` to prevent underflow.
  - `include/linux/susfs_def.h`: Parenthesized `SUSFS_IS_INODE_*` macros against operator-precedence bugs.
  - `drivers/kernelsu/feature/selinux_hide.c`: Added `backup_sepolicy` NULL guard before `__security_context_to_sid_with_policy()`.
- **Strict Zero-Drift KMI/ABI Gate:** Unchanged hard fail (`missing == 0`, `drifted == 0`, `conflicts == 0`, `min_stock >= 5000`, Kleaf KMI violations `== 0`) verified specifically against `6.6.56`'s `common/android/abi_gki_aarch64.stg`.

## [v0.4.0-alpha.1] - 2026-12-19 (Experimental — Complete Audit & Upgrade)

### Upgraded Components (Audited 2026-12-19, Centralized in `config/targets.json`)
- **KernelSU-Next (`pershoot/KernelSU-Next` `dev-susfs`):** `8f41fd04a15b` -> `ca03c0f9b08dbf74694f3f5480bb39c9df3c43f2` (upstream `dev` `637c18ba359e`, separating KSU marks from `TIF_SYSCALL_TRACEPOINT`, GKI version check fix, and LKM/SUSFS coexistence in `Kbuild`).
- **SUSFS (`simonpunk/susfs4ksu` `gki-android15-6.6` `v2.4.0`):** `d04eb3aea3af` -> `5391c3b97e52e2b3554893cec6ee57f9f921dd61` (expanded `scripts/kallsyms.c` symbol list and renamed `susfs_fsnotify_group` / `susfs_watch_dir_data_media_0`), retaining `pershoot/susfs4ksu` coexistence commits `6387756d` & `161c058f`.
- **NoMount-Suite (`Bouteillepleine/NoMount-Suite`):** `1815a8cc434b` -> `903d84f8428ea13c15426a49c6c4a4bff13eb7a7` (release tag `v1.3.222`, hookless Prism VFS engine `v1.36.14`).
- **Cloaks & CVE Patch Repo (`Bouteillepleine/kernel_patches`):** `51bf2d986a7e` -> `325ec1a70eca971a9d48cff97c07e46d1296450e` (native 40-hex `NOMOUNT_REF` commit support, `common/seq_lseek_null_guard.patch`, updated SUSFS reconciler).
- **GitHub Actions Workflow:** Upgraded official actions to Node 24 releases (`actions/checkout@v6`, `actions/cache@v6`, `actions/upload-artifact@v7`, `actions/download-artifact@v8`).

### Fixed & Hardened
- Version-aware `fsnotify_mark` slab-leak fix, `smp_load_acquire`/`smp_store_release` bootconfig pairing, lock-safe seccomp preservation, v2 `/proc/kallsyms` filtering, `PATCH_VBMETA_FLAG=0`, and strict zero-drift `scripts/abi_gate.sh`.

## [v0.3.0-alpha.1] - 2026-12-15 (Experimental — Kernel Audit Hardening & 6.6 CVE Backports)
- Switched Kleaf to Clang ThinLTO (`--lto=thin`), enabled BBR default TCP congestion control, integrated KMI-safe 6.6 CVE backports, and upgraded AnyKernel3 binaries to native ARM64 `aarch64`.

## [v0.2.0-alpha.1] - Experimental
- Integrated NoMount Prism VFS, `_pathhide`, `_ghost`, `_hook`, and deterministic SUSFS `v2.4.0` reconciliation.

## [v0.1.0-alpha.1] - Unreleased / Experimental
- Initial independent Android 15 GKI 6.6 (`android15-6.6`) kernel build repository for Nubia RedMagic 10 Pro (`NX789J` / `NX789S`, Qualcomm SM8750 / `sun` / `aston`).
