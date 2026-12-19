# SUSFS Hardening & Optional NoMount Notes (`android15-6.6` / `6.6.56`)

## Variant Strategy (Stability First)

- **`ksun-susfs` (default / recommended daily driver):** KernelSU-Next + Phase 2 suspend-hardened SUSFS `v2.4.0` (`simonpunk/susfs4ksu`, `gki-android15-6.6`). **NoMount, `_pathhide`, `_ghost`, `_hook`, and synthetic `setprocattr` credential allocation are excluded by default.**
- **`ksun-only` (most stable rooted variant):** Pure KernelSU-Next (`# CONFIG_KSU_SUSFS is not set`, `config/ksun_only.fragment`) with **zero SUSFS VFS hooks** and **zero NoMount**.
- **`ksun-susfs-nomount` (optional / experimental, OFF by default):** Opt-in build layering NoMount Prism VFS (`CONFIG_NOMOUNT=y`) + `_hook` / `_pathhide` / `_ghost` + `equalise_setprocattr_pershoot.py`. Disabled by default because NoMount adds ~9,000+ lines of VFS/slab/Netlink-29 interposition that increases screen-off/suspend risk.
- **`vanilla`:** Pure AOSP `6.6.56` + BBR + `avoid_extra_s2idle_wake_attempts.patch` + 6.6 CVE backports.

## Audited Component Provenance (`config/targets.json`)

- **KernelSU-Next:** `pershoot/KernelSU-Next` (`dev-susfs`, `ca03c0f9b08dbf74694f3f5480bb39c9df3c43f2`, upstream `dev` `637c18ba359e`)
- **SUSFS:** `simonpunk/susfs4ksu` (`gki-android15-6.6`, `5391c3b97e52e2b3554893cec6ee57f9f921dd61`, `v2.4.0`) + `pershoot/susfs4ksu` coexistence commits `6387756d` & `161c058f`
- **PM / CVE / Reconciler:** `Bouteillepleine/kernel_patches` (`325ec1a70eca971a9d48cff97c07e46d1296450e`) — `avoid_extra_s2idle_wake_attempts.patch`, `seq_lseek_null_guard.patch`, 6.6 CVEs, and `apply_susfs_kernel.sh` (asserting all 7 SUSFS guard sites)
- **Optional NoMount:** `Bouteillepleine/NoMount-Suite` (`v1.3.222`, `903d84f8428ea13c15426a49c6c4a4bff13eb7a7`, engine `v1.36.14`) — opt-in only

## Phase 2 Suspend, VFS, RCU & Memory-Safety Hardening (`patches/harden_kernel.py`)

Every SUSFS and KernelSU-Next hook active on `ksun-susfs` is audited and hardened specifically for screen-off / `s2idle` / deep-sleep stability:

1. **Freezable Workqueues & Passive fsnotify (`fs/susfs.c`, `setuid_hook.c`, `dispatch.c`):**
   - `susfs_extra_works` (runs `kern_path()` on FUSE `/sdcard`) moved from `system_wq` -> `system_freezable_wq` so it cannot block suspend in D-state while FUSE daemons are frozen.
   - `sdcard_cleanup_dwork` (calls `static_branch_disable()` -> `cpus_read_lock()`/`stop_machine()`) moved from `system_unbound_wq` -> `system_freezable_wq`.
   - `susfs_watch_dir_data_media_0` changed from synchronous `FS_OPEN_PERM` to passive `FS_OPEN`.
   - Version-aware `fsnotify_mark` slab-leak fix and error-path group cleanup.
2. **VFS & RCU Crash Elimination:**
   - `fs/open.c::do_faccessat()`: Added `if (IS_ERR(fname)) return PTR_ERR(fname);` before hooks and `putname(fname)`.
   - `fs/namei.c::lookup_fast()`: Removed illegal `d_lookup_done()` inside `rcu_read_lock()` (`LOOKUP_RCU`), replaced double `dentry->d_inode` deref with `READ_ONCE(dentry->d_inode)`, and guarded `OPEN_REDIRECT` dentry/inode pointers.
   - `fs/readdir.c` (all 5 `filldir*` callbacks): Added `susfs_is_current_proc_umounted_app()` (UID `>= 10000`) fast-path before `ilookup()`/`iput()` so root/system/vendor/display/power HALs bypass inode lookup during `readdir`.
   - `mm/memory.c::__access_remote_vm()`: Fixed post-GUP `vma` check + `put_page(page)`.
   - `fs/namespace.c::susfs_get_non_sus_vfsmnt_from_vfsmnt()`: Added `mntget()`/`dget()` on error fallback to match `fs/statfs.c`'s `dput()`/`mntput()`.
   - `security/selinux/hooks.c::susfs_selinux_inode_setxattr()`: Guarded `size > 0` before `str[size - 1]`.
   - `include/linux/susfs_def.h`: Parenthesized all `SUSFS_IS_INODE_*` macros.
3. **RCU, NULL & Locking Discipline:**
   - Replaced 4x blocking `synchronize_rcu()` before `kfree_rcu(old_bitmap, rcu)` with `if (old_bitmap) kfree_rcu(...)`.
   - Added `!inode || !inode->i_mapping || !inode->i_sb` guard in `susfs_is_inode_sus_path()` and `list_empty(&LH_SUS_PATH_LOOP) || !ksu_cred` fast-path in `susfs_run_sus_path_loop()`.
   - Added `backup_sepolicy` NULL guard in `drivers/kernelsu/feature/selinux_hide.c`.
   - Paired `smp_store_release` / `smp_load_acquire` + NULL guard on `fake_cmdline_or_bootconfig`, `down_read(&uts_sem)` snapshots, AVD rule cap (`4096`) with `GFP_KERNEL`, ~744 KiB `.bss` reduction, and lock-safe seccomp preservation.

## KMI Safety & Responsible Use

- **Zero Struct Drift:** No exported GKI struct layout is touched; `CONFIG_FANOTIFY` remains disabled and `/proc/config.gz` remains authentic.
- **Responsible Use:** SUSFS and optional NoMount are provided strictly as open-source Linux VFS and root-environment management subsystems for kernel engineering on user-owned hardware. This repository does **not** document, support, or endorse bypassing third-party application security, anti-cheat, banking protections, DRM, or device-integrity enforcement.
