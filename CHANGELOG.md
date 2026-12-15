# Changelog

All notable changes to `android_kernel_nubia_NX789J_KernelSU-Next_SUSFS` are documented here.

## [v0.2.0-alpha.1] - Experimental

### Added
- **NoMount Hookless Prism VFS (`CONFIG_NOMOUNT=y`):** Integrated `Bouteillepleine/NoMount-Suite` (`1815a8cc434b`, engine `v1.36.14`) with `vfs_map_meta_override`, `nm_inode_hidden_from_caller`, `FIONREAD`/`FIOQSIZE`, flock EOF, and open-gate redirection hooks.
- **Zero-KMI-Drift Kernel Hiding Stack (`Bouteillepleine/kernel_patches` `51bf2d986a7e`):**
  - `_pathhide` (`fs/pathhide.c`): Masks hidden library mappings from `maps`/`smaps`/`smaps_rollup`/`numa_maps`/`map_files`, `pagemap`, `mincore(2)`, and `VmSize`/`VmPeak`/`statm` accounting.
  - `_ghost` (`fs/proc/ghost.c`): Existence cloak across VFS syscalls (`statx`, `statfs`, `access`, `open`, `O_PATH`, `ENOTDIR`, `linkat`/`renameat2`/`unlinkat`, `readlinkat`, `truncate`/`utimes`/`chmod`/`chown`, `xattr`), `mountinfo`/`mounts`/`mountstats`, UNIX sockets, `getpriority`/`setpriority`, and `TracerPid`.
  - `_hook` + `patches/equalise_setprocattr_pershoot.py`: SELinux policy-edge masking, UID-gated AVC audit filtering, `selinuxfs` poison-input timing equalisation, and `/proc/self/attr/current` parse timing equalisation across both `pershoot/KernelSU-Next` and SUSFS `hooks.c`.
  - `patches/hide_nomount_kallsyms.py`: Extended `/proc/kallsyms` build-time symbol hiding covering NoMount, `_pathhide`, `_ghost`, and `_hook` symbols.
- Deterministic SUSFS v2.4.0 coexistence reconciliation (`apply_susfs_kernel.sh` + 7 guard-site assertions + deferred `ghost_statfs_susfs.patch` + full `apply_nomount_stack.sh verify`).
- Updated pinned `pershoot/KernelSU-Next` `dev-susfs` commit to `8f41fd04a15b639bdfe8424058631830a3635bf1` and added explicit commit fetch fallback before detached checkout.
- Updated artifact suffix to `KSUN_SUSFS_NOMOUNT` and added `--nomount-commit` / `--bp-patches-commit` build & CI overrides.

## [v0.1.0-alpha.1] - Unreleased / Experimental

### Added
- Initial independent Android 15/16 GKI 6.6 (`android15-6.6`) kernel build repository for Nubia RedMagic 10 Pro (`NX789J` / `NX789S`, Qualcomm SM8750 / `sun` / `aston`).
- Verified stock GKI baseline pinning:
  - `2025-07` (`6.6.92-android15-8`, tag `android15-6.6-2025-07_r10`, RedMagicOS 11 / Android 16).
  - `2024-11` (`6.6.56-android15-8`, tag `android15-6.6-2024-11_r7`, RedMagicOS 10 / Android 15).
- Built-in KernelSU-Next (`pershoot/KernelSU-Next` `dev-susfs`, commit `9629ddc1f9575f8bf3e46608e6228ca161b0ded4`, default UAPI `v5`).
- Built-in SUSFS `v2.4.0` (`simonpunk/susfs4ksu` `gki-android15-6.6`, commit `d04eb3aea3afe4e56863b5e6d4cdc25eca935e3e` + coexistence commits `6387756d`, `161c058f`).
- Safety & concurrency fixes (`patches/harden_kernel.py`) for `fsnotify_mark` lifetime in `fs/susfs.c` and `uts_sem`/fd guard in `supercall.c`.
- Strict zero-drift KMI/ABI gate (`scripts/abi_gate.sh`), device-guarded script suite (`setup.sh`, `build.sh`, `clean.sh`, `package.sh`, `verify.sh`, `mkbootimg_v4.py`), slot-aware AnyKernel3 installer with automatic stock `boot` backup, and GitHub Actions CI/CD workflow.
