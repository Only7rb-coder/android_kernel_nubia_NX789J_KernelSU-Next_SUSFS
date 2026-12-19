# Changelog

All notable changes to `android_kernel_nubia_NX789J_KernelSU-Next_SUSFS` are documented here.

## [v0.4.0-alpha.1] - 2026-12-19 (Experimental — Complete Audit & Upgrade)

### Upgraded Components (Audited 2026-12-19, Centralized in `config/targets.json`)
- **KernelSU-Next (`pershoot/KernelSU-Next` `dev-susfs`):** `8f41fd04a15b` -> `ca03c0f9b08dbf74694f3f5480bb39c9df3c43f2` (upstream `dev` `637c18ba359e`, separating KSU marks from `TIF_SYSCALL_TRACEPOINT`, GKI version check fix, and LKM/SUSFS coexistence in `Kbuild`).
- **SUSFS (`simonpunk/susfs4ksu` `gki-android15-6.6` `v2.4.0`):** `d04eb3aea3af` -> `5391c3b97e52e2b3554893cec6ee57f9f921dd61` (expanded `scripts/kallsyms.c` symbol list and renamed `susfs_fsnotify_group` / `susfs_watch_dir_data_media_0`), retaining `pershoot/susfs4ksu` coexistence commits `6387756d` & `161c058f`.
- **NoMount-Suite (`Bouteillepleine/NoMount-Suite`):** `1815a8cc434b` -> `903d84f8428ea13c15426a49c6c4a4bff13eb7a7` (release tag `v1.3.222`, hookless Prism VFS engine `v1.36.14`).
- **Cloaks & CVE Patch Repo (`Bouteillepleine/kernel_patches`):** `51bf2d986a7e` -> `325ec1a70eca971a9d48cff97c07e46d1296450e` (native 40-hex `NOMOUNT_REF` commit support, `common/seq_lseek_null_guard.patch`, updated SUSFS reconciler).
- **GitHub Actions Workflow:** Upgraded official actions to Node 24 releases (`actions/checkout@v6`, `actions/cache@v6`, `actions/upload-artifact@v7`, `actions/download-artifact@v8`).

### Fixed & Hardened
- **`patches/harden_kernel.py`:**
  - Made `patch_susfs()` version-aware so `fsnotify_mark` slab-leak and error-cleanup hardening applies cleanly to both `susfs_fsnotify_group` / `susfs_watch_dir_data_media_0` (`>= 5391c3b`) and legacy `g` / `g_watch`.
  - Paired `susfs_spoof_cmdline_or_bootconfig()` reader with `smp_load_acquire` + NULL guard matching the `smp_store_release` writer fix.
  - Hardened `patch_ksun_seccomp_preserve()` to acquire `sighand->siglock` before reading `current->seccomp.mode`/`filter` (preventing sibling `TSYNC` races) and whitelisted modern Linux mount API (`fsopen`, `fsconfig`, `fsmount`, `move_mount`, `open_tree`, `mount_setattr`), `capset`, and `syslog`.
  - Made `patch_selinux_dirty_edges()` gracefully skip when `_hook` is absent (enabling clean NoMount-free `ksun-susfs` builds).
- **`patches/hide_nomount_kallsyms.py` (v2):** Closed ~20 symbol leaks under `CONFIG_KALLSYMS_ALL=y` (`ph_*` / `__initcall_pathhide` from `pathhide.c`, `gh_rule_*` from `ghost.c`, and `susfs_avd_rule_count`, `susfs_bootconfig_mutex`, `susfs_free_mark`, `selinux_mask_dirty_edges` from `harden_kernel.py`).
- **`scripts/abi_gate.sh` (Strict Zero-Drift Hardening):** Added canonical `.stg` resolution, 5,000-symbol minimum KMI sanity floor (eliminates 0-symbol false-positive passes), duplicate conflicting CRC detection, explicit `Status : PASSED|FAILED` & `abi-gate.json` output, and hard CI release-job re-assertion.
- **`scripts/build.sh`:** Fixed double-quoted `KSU_VERSION_TAG` in `Kbuild`, removed dead `CONFIG_KPROBES` sed, updated `apply_nomount_stack.sh` integration for `325ec1a` native 40-hex `NOMOUNT_REF`, added `--cve-backports` + `seq_lseek_null_guard.patch`, unified all pinned commits/tags in `config/targets.json`, and added UTC structured logging + `ERR` traps across scripts.
- **Build Variants & Fragments:** Split `CONFIG_NOMOUNT=y` into `config/nomount.fragment`, removed `# nocheck` from `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y`, explicitly disabled `CONFIG_KSU_DEBUG`, and added clean 3-variant support (`ksun-susfs-nomount`, `ksun-susfs`, `vanilla`).
- **AnyKernel3 & Packager (`anykernel3/anykernel.sh`, `scripts/package.sh`, `scripts/mkbootimg_v4.py`):** Changed `PATCH_VBMETA_FLAG=auto` -> `PATCH_VBMETA_FLAG=0` (prevents NX789J vbmeta bootloader loop), added dynamic `kernel.string` stamping, free-space (>= 100 MiB) + size (>= 16 MiB) verified backup with fallback & partial-file cleanup, 96 MiB boot partition overflow guard, and slot-specific recovery instructions.
- **CI & Docs:** Added `pull_request` static checks, 2D `patch_level` x `variant` matrix (`both-stock`, `all-ksun`, `all`), hard release-job ABI gate check, `uname -r` -> build version matching table, and fixed stale Kconfig/filename claims across `README.md`, `docs/*`, `patches/append_fragment.py`, and `patches/README.md`.

## [v0.3.0-alpha.1] - 2026-12-15 (Experimental — Kernel Audit Hardening & 6.6 CVE Backports)

### Added & Hardened
- Switched Kleaf build from `--config=fast` to full Clang ThinLTO (`--lto=thin`, `CONFIG_LTO_CLANG_THIN=y`) with 16 GB CI swap for linking.
- Enabled BBR as default TCP congestion control (`CONFIG_DEFAULT_BBR=y`, `CONFIG_DEFAULT_TCP_CONG="bbr"`).
- Integrated KMI-safe 2025/2026 Linux 6.6 CVE security backports from `Bouteillepleine/kernel_patches/common/cve/6.6/`.
- Expanded `patches/harden_kernel.py`:
  - Preserved Android seccomp filters (`mode=2`) on root grant instead of tearing down `disable_seccomp()`.
  - Hardened `fs/pathhide.c` and `fs/proc/ghost.c` with lockless RCU rule snapshots and zero-rule fast paths.
  - Added NULL-checked `selinux_mask_dirty_edges()` parity in `susfs_security_compute_av_user()`, `fs/susfs.c` `.bss` hash-table shrinking (~744 KiB RAM savings), AVD rule capping (4096), `uts_sem` snapshots, `fake_cmdline_or_bootconfig` mutex + `smp_store_release`, and quiet release macros + Netlink proto 29 filtering in `fs/nomount.h`.
  - Fixed `BIT_ULL(CAP_DAC_READ_SEARCH)` and `set_cred_ucounts()` error handling in `app_profile.c`.
- Silenced SUSFS release logging (`# CONFIG_KSU_SUSFS_ENABLE_LOG is not set`), disabled unused Samsung RKP/KDP/DEFEX Kconfigs on SM8750, and aligned AVB `com.android.build.boot.os_version` (`16` for RMOS 11 / `2025-07+`, `15` for RMOS 10 / `2024-11`).
- Upgraded bundled `anykernel3/` binaries to native ARM64 `aarch64` (`osm0sis/AnyKernel3` `41f04bd`).

## [v0.2.0-alpha.1] - Experimental

### Added
- **NoMount Hookless Prism VFS (`CONFIG_NOMOUNT=y`):** Integrated `Bouteillepleine/NoMount-Suite` (`1815a8cc434b`, engine `v1.36.14`).
- **Zero-KMI-Drift Kernel Hiding Stack (`Bouteillepleine/kernel_patches` `51bf2d986a7e`):** `_pathhide`, `_ghost`, `_hook`, `patches/equalise_setprocattr_pershoot.py`, and `patches/hide_nomount_kallsyms.py`.
- Deterministic SUSFS v2.4.0 coexistence reconciliation (`apply_susfs_kernel.sh` + 7 guard-site assertions + deferred `ghost_statfs_susfs.patch` + `apply_nomount_stack.sh verify`).
- Updated pinned `pershoot/KernelSU-Next` `dev-susfs` commit to `8f41fd04a15b639bdfe8424058631830a3635bf1`.

## [v0.1.0-alpha.1] - Unreleased / Experimental

### Added
- Initial independent Android 15/16 GKI 6.6 (`android15-6.6`) kernel build repository for Nubia RedMagic 10 Pro (`NX789J` / `NX789S`, Qualcomm SM8750 / `sun` / `aston`).
- Verified stock GKI baseline pinning (`2025-07` `6.6.92` `r10` for RedMagicOS 11 and `2024-11` `6.6.56` `r7` for RedMagicOS 10).
- Built-in KernelSU-Next (`pershoot/KernelSU-Next` `dev-susfs`, default UAPI `v5`), SUSFS `v2.4.0`, initial `patches/harden_kernel.py`, `scripts/abi_gate.sh`, AnyKernel3 installer, and GitHub Actions CI/CD workflow.
