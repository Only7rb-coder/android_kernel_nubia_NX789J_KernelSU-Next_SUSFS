# Nubia RedMagic 10 Pro / 10S Pro (`NX789J` / `NX789S`) — Android 15 GKI `6.6.56` Stability Kernel (KernelSU-Next + Hardened SUSFS)

Reproducible Pure AOSP **Android 15 GKI 2.0 (`android15-6.6-2024-11_r7`, exact `6.6.56`)** kernel builder, screen-off/suspend hardening patchset, strict zero-drift KMI/ABI verification gate, slot-aware AnyKernel3 packager, and GitHub Actions CI/CD pipeline for the **Nubia RedMagic 10 Pro / 10S Pro (`NX789J` / `NX789S`, Qualcomm Snapdragon 8 Elite `SM8750`, platform `sun`, board `aston`)**.

> **Locked Stock Baseline: Exact `6.6.56` (`android15-6.6-2024-11_r7` / RedMagicOS 10)**
>
> - **Priority #1 is screen-off, suspend (`s2idle`), and deep-sleep stability.**
> - `6.6.92` (`2025-07`) and newer quarterly GKI baselines are **intentionally locked out** because flashing a newer GKI sublevel onto stock `6.6.56` `vendor_boot` / `vendor_dlkm` modules triggers screen-off display/PM/RPMh/cgroup-freezer restarts.
> - **Zero-Drift KMI/ABI Gate:** Strictly enforced against `6.6.56`'s `common/android/abi_gki_aarch64.stg` (`Missing symbols: 0`, `CRC mismatches: 0`, `>= 5000` symbol floor) on every build and again before release publishing.
> - **NoMount is optional and OFF by default** (`ksun-susfs-nomount` is opt-in only via `--variant ksun-susfs-nomount`).

---

## 1. Root Cause of Screen-Off / Suspend Restarts (Resolved in `v0.5.0`)

Our kernel audit identified **three compounding failure mechanisms** behind screen-off and deep-sleep reboots on RedMagicOS 10 (`NX789J`):

1. **Mismatched GKI Baseline (`6.6.92` flashed over stock `6.6.56` vendor modules):** Even when KMI CRCs match, 36 upstream stable releases (`6.6.56` -> `6.6.92`) change `s2idle`, PSCI, RPMh, cgroup v2 freezer, binder, and DRM/panel power-down behavior expected by stock SM8750 `.ko` drivers (`msm_drm`, `kgsl`, `qcom_rpmh`, `cnss2`, `ipa`, `ufs_qcom`). The build system is now **hard-locked to `2024-11` (`android15-6.6-2024-11_r7` / exact `6.6.56`)** and aborts if the synced tree differs.
2. **SUSFS `v2.4.0` & KSU-Next VFS / RCU / Workqueue / Refcount Bugs (`patches/harden_kernel.py`):**
   - `fs/open.c::do_faccessat()` passed `fname = getname_flags(...)` directly into hooks and `putname(fname)` **without `IS_ERR(fname)` checking** (`putname(ERR_PTR)` kernel panic on `EFAULT`/`ENAMETOOLONG`).
   - `fs/namei.c::lookup_fast()` illegally called `d_lookup_done()` inside `rcu_read_lock()` (`LOOKUP_RCU`) and double-read `dentry->d_inode` without `READ_ONCE()` (TOCTOU NULL deref under concurrent `d_delete()`).
   - `fs/readdir.c` unconditionally ran `ilookup()`/`iput()` for **all UIDs** (including root, `system`, `surfaceflinger`, and power/display HALs during screen-off) while holding directory iteration locks. Now gated behind an app-UID (`>= 10000`) fast-path.
   - `susfs_extra_works` (`kern_path()` on FUSE `/sdcard`) ran on non-freezable `system_wq` and `sdcard_cleanup_dwork` (`static_branch_disable()` -> `cpus_read_lock()` + `stop_machine()`) ran on non-freezable `system_unbound_wq`, stalling suspend/CPU-hotplug when userspace FUSE daemons are frozen. Both are now switched to `system_freezable_wq`.
   - `susfs_watch_dir_data_media_0` used synchronous `FS_OPEN_PERM` instead of passive `FS_OPEN`, and `fs/susfs.c` ran 4x blocking `synchronize_rcu()` before `kfree_rcu()` without NULL checks.
   - Fixed refcount underflow in `fs/namespace.c::susfs_get_non_sus_vfsmnt_from_vfsmnt()`, post-GUP `vma` check + `put_page()` in `mm/memory.c::__access_remote_vm()`, `size == 0` underflow in `security/selinux/hooks.c`, parenthesization in `include/linux/susfs_def.h`, `backup_sepolicy` NULL guard in `selinux_hide.c`, and applied Sultan Alsawaf's `avoid_extra_s2idle_wake_attempts.patch`.
3. **Optional NoMount VFS/Slab/Netlink Surface:** NoMount (`fs/nomount.c` + `_pathhide` + `_ghost` + `_hook`) adds ~9,000+ lines of VFS interposition and synthetic `setprocattr` credential allocation. It is now **OFF by default** and strictly opt-in.

---

## 2. Device & Pinned Component Overview

All pinned commits live in [`config/targets.json`](config/targets.json) and are enforced by `scripts/build.sh` and `scripts/verify.sh`.

| Property | Verified Specification |
|---|---|
| **Device** | Nubia RedMagic 10 Pro (`NX789J`) & RedMagic 10 Pro+ / 10S Pro (`NX789S`, SM8750 GKI 6.6.56) |
| **SoC / Platform / Board** | Qualcomm Snapdragon 8 Elite (`SM8750`) / `sun` / `aston` |
| **Architecture & Page Size** | `arm64` (`aarch64`), **4K pages** (`CONFIG_ARM64_4K_PAGES=y`) |
| **Locked GKI Baseline (`2024-11`)** | **`6.6.56-android15-8-g38447e018c92-ab12829524-4k`** (`android15-6.6-2024-11_r7`, commit `38447e018c92f6ae182067a02a6954fa92b33a73`, RedMagicOS 10 / Android 15) |
| **Build System** | Google **Kleaf** (`tools/bazel`, Android Clang + **ThinLTO** `CONFIG_LTO_CLANG_THIN=y`) |
| **KernelSU-Next** | `pershoot/KernelSU-Next` `dev-susfs` commit `ca03c0f9b08dbf74694f3f5480bb39c9df3c43f2` (upstream `dev` `637c18ba359e`, default UAPI `v5` for Manager `v3.4.2`, configurable `5`/`6`/`7`/`upstream`) |
| **SUSFS (Hardened)** | `simonpunk/susfs4ksu` `gki-android15-6.6` commit `5391c3b97e52e2b3554893cec6ee57f9f921dd61` (`v2.4.0`) + `pershoot/susfs4ksu` coexistence commits `6387756d` & `161c058f` + Phase 2 VFS/RCU/suspend hardening |
| **PM / Stability & 6.6 CVEs** | `Bouteillepleine/kernel_patches` commit `325ec1a70eca971a9d48cff97c07e46d1296450e` (`avoid_extra_s2idle_wake_attempts.patch`, `seq_lseek_null_guard.patch`, KMI-safe 6.6 CVE backports) |
| **NoMount (Optional / OFF by default)** | `Bouteillepleine/NoMount-Suite` `v1.3.222` commit `903d84f8428ea13c15426a49c6c4a4bff13eb7a7` (opt-in `--variant ksun-susfs-nomount` only) |
| **AnyKernel3** | `osm0sis/AnyKernel3` commit `41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1` with native ARM64 `aarch64` tools and `PATCH_VBMETA_FLAG=0` |
| **Boot Partition Layout** | A/B (`boot_a`/`boot_b`), Header v4, 96 MiB (`100663296` bytes), uncompressed ARM64 `Image`, `ramdisk_size=0`, AVB OS `15` |
| **License** | GNU General Public License v2.0 (`LICENSE`) |

---

## 3. Strict Version Matching (`uname -r`) & Clean Build Variants

**CRITICAL:** Before flashing, run `adb shell uname -r` on your stock firmware and verify it starts with **`6.6.56-android15-8-`**.

| Stock `adb shell uname -r` | Stock Firmware | Compatibility |
|---|---|---|
| `6.6.56-android15-8-g38447e018c92-...-4k` | RedMagicOS 10 (Android 15) | **EXACT MATCH — Use this repository (`2024-11` / `6.6.56`)** |
| `6.6.92-android15-8-...-4k` or other sublevels | RedMagicOS 11 / other OTA | **DO NOT MIX** — sublevel mismatch causes screen-off/suspend instability |

### Build Variants (`--variant`)

| Variant | Artifact Suffix | Included Stack | Stability Profile & Use Case |
|---|---|---|---|
| **`ksun-susfs`** *(default / recommended)* | `KSUN_SUSFS` | KernelSU-Next + Hardened SUSFS `v2.4.0` + `s2idle` / VFS / RCU / freezable-wq fixes + v2 kallsyms filter (no NoMount) | **Recommended daily driver** — root + root-hiding with suspend-hardened VFS |
| **`ksun-only`** *(most stable)* | `KSUN_ONLY` | Pure KernelSU-Next (`CONFIG_KSU=y`, `# CONFIG_KSU_SUSFS is not set`) + `s2idle` & 6.6 CVE fixes (zero SUSFS VFS hooks, no NoMount) | **Most stable rooted build** — minimal delta over stock `6.6.56` |
| `ksun-susfs-nomount` *(optional / opt-in)* | `KSUN_SUSFS_NOMOUNT` | `ksun-susfs` + NoMount Prism VFS (`v1.36.14`) + `_hook` / `_pathhide` / `_ghost` + `setprocattr` equalisation | Experimental opt-in only — higher VFS/suspend surface |
| `vanilla` | `Vanilla` | Pure AOSP `6.6.56` + BBR + `s2idle` + KMI-safe 6.6 CVE backports | Clean control build for hardware/suspend baseline comparison |

---

## 4. Exact Build Commands (`6.6.56` / `2024-11`)

```bash
# 1. Static validation (schema, 6.6.56 baseline lock, Kconfig fragments, CI parity, shell/Python syntax, ARM64 tools)
./scripts/verify.sh --static

# 2. Recommended daily driver: 6.6.56 + KernelSU-Next + Hardened SUSFS (no NoMount)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs

# 3. Most stable rooted build: 6.6.56 + KernelSU-Next only (no SUSFS VFS hooks, no NoMount)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-only

# 4. Pure stock-equivalent control build: 6.6.56 Vanilla
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant vanilla

# 5. Optional / experimental NoMount build (OFF by default)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs-nomount

# 6. Clean outputs (add --all to also remove ./work)
./scripts/clean.sh
```

In GitHub Actions, pushes to `main` automatically build and zero-drift ABI-verify **both** `2024-11 / ksun-susfs` and `2024-11 / ksun-only`. Trigger **Actions -> Build NX789J GKI 6.6.56 Kernel -> Run workflow** for manual variant selection (`ksun-susfs`, `ksun-only`, `stable-both`, `vanilla`, or opt-in `ksun-susfs-nomount`). See [`docs/BUILD.md`](docs/BUILD.md).

---

## 5. Partition Layout & Critical Safety Rules

| Partition | Size | Role | Touched by This Kernel? |
|---|---:|---|---|
| `boot_a` / `boot_b` | 96 MiB (`100663296` B) | Header v4, uncompressed ARM64 GKI `Image`, `ramdisk_size=0` | **Yes (Target)** |
| `init_boot_a` / `init_boot_b` | 8 MiB (`8388608` B) | Generic Android first-stage ramdisk | **No — Do NOT overwrite** |
| `vendor_boot_a` / `vendor_boot_b` | 96 MiB (`100663296` B) | DTB, vendor ramdisk, cmdline, bootconfig, early `.ko` modules | **No — Do NOT overwrite** |
| `dtbo_a` / `dtbo_b` | 18 MiB (`18874368` B) | Device Tree Overlays | **No — Do NOT overwrite** |
| `recovery_a` / `recovery_b` | 100 MiB (`104857600` B) | Recovery image | **No — Do NOT overwrite** |

1. **Verify `uname -r` is `6.6.56-*` first.** Do not flash `6.6.92` on stock `6.6.56` firmware or vice versa.
2. **Back up BOTH `boot_a` and `boot_b` to a PC before flashing.**
3. **NEVER disable `vbmeta` verity via `fastboot` on NX789J** (`fastboot flash vbmeta --disable-verity --disable-verification` causes a bootloader loop on RedMagic 10 Pro). `anykernel.sh` strictly enforces `PATCH_VBMETA_FLAG=0`.

---

## 6. Flashing & Recovery Quick Reference

Full step-by-step instructions and pstore diagnostic capture are in [`docs/FLASHING_AND_RECOVERY.md`](docs/FLASHING_AND_RECOVERY.md).

1. Verify checksums: `sha256sum -c SHA256SUMS.txt`
2. Recommended: test-boot non-destructively first (`fastboot boot boot_NX789J_Android15_6.6.56_KSUN_SUSFS.img`) and verify 5+ minutes of screen-off deep sleep before flashing persistently, OR flash `AK3_NX789J_Android15_6.6.56_KSUN_SUSFS.zip` (or `*_KSUN_ONLY.zip`) via recovery / Kernel Flasher.
3. **Fastboot Recovery (if bootloop or unexpected reboot occurs):**
   ```bash
   # Hold Power + Volume Down to enter Fastboot
   fastboot getvar current-slot
   fastboot flash boot_a stock_boot_a.img   # or boot_b matching current-slot
   fastboot reboot
   # Alternate slot fallback if the inactive slot still holds intact stock firmware:
   # fastboot --set-active=other && fastboot reboot
   ```
4. **Capture pstore logs if debugging a reboot:**
   ```bash
   adb shell "su -c 'cat /sys/fs/pstore/console-ramoops-0'" > console-ramoops-0.txt
   ```

---

## 7. Repository Structure

```text
.
├── .github/workflows/build.yml   # CI/CD (PR static check -> locked 6.6.56 Kleaf matrix + strict ABI gate -> gated release)
├── anykernel3/                   # Slot-aware AnyKernel3 packager (PATCH_VBMETA_FLAG=0, verified backup, ARM64 tools)
├── config/
│   ├── targets.json              # Single source of truth: locked 2024-11 (6.6.56), pinned SHAs, variants
│   ├── nx789j_gki.fragment       # Zero-drift base GKI Kconfig fragment (4K, BBR, OverlayFS, kallsyms)
│   ├── ksun_only.fragment        # Pure KernelSU-Next Kconfig fragment (# CONFIG_KSU_SUSFS is not set)
│   ├── ksun_susfs.fragment       # KernelSU-Next + Hardened SUSFS v2.4.0 Kconfig fragment
│   └── nomount.fragment          # Optional NoMount Prism VFS fragment (ksun-susfs-nomount only)
├── docs/
│   ├── ARCHITECTURE.md           # GKI 2.0, KMI/ABI contract, and SM8750 partition layout
│   ├── BUILD.md                  # Local and GitHub Actions build instructions (6.6.56)
│   ├── FLASHING_AND_RECOVERY.md  # Exact version matching, flashing, backup, fastboot recovery & pstore guide
│   └── SUSFS_NOTES.md            # SUSFS hardening, optional NoMount boundaries, and KMI safety
├── patches/                      # Deterministic, idempotent Python hardening & compatibility helpers
├── scripts/
│   ├── setup.sh                  # Host tool verification & locked 2024-11 (6.6.56) AOSP manifest sync
│   ├── build.sh                  # Locked 6.6.56 sync, patch, harden, Kleaf ThinLTO compile, verify & package
│   ├── clean.sh                  # Path-guarded cleanup of dist/ and optional work/
│   ├── package.sh                # Dynamic AnyKernel3 ZIP + Image.gz + 96 MiB AVB v4 boot.img + SHA256SUMS.txt
│   ├── verify.sh                 # Static schema/syntax/parity validator & post-build kernel/ABI/hardening suite
│   ├── abi_gate.sh               # Strict zero-drift Module.symvers vs 6.6.56 abi_gki_aarch64.stg CRC gate
│   └── mkbootimg_v4.py           # Pure GKI Header v4 boot.img builder with 96 MiB overflow guard
├── CHANGELOG.md
├── LICENSE                       # GNU GPLv2
└── THIRD_PARTY_NOTICES.md
```

---

## 8. Responsible Use & Credits

SUSFS and optional NoMount are integrated strictly as open-source Linux VFS and root-environment management subsystems for kernel engineering on user-owned hardware. This repository does **not** document, support, or endorse workflows for bypassing third-party application security, anti-cheat, banking protections, DRM, or platform device-integrity enforcement.

- **Linux Kernel & AOSP GKI (`android15-6.6-2024-11_r7`):** Linux contributors & Google AOSP (GPLv2)
- **KernelSU-Next:** [KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next) & [pershoot](https://github.com/pershoot/KernelSU-Next) (GPLv2)
- **SUSFS:** [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) (GPLv2)
- **s2idle Fix & Kernel Patches:** Sultan Alsawaf (`avoid_extra_s2idle_wake_attempts.patch`), [Bouteillepleine/kernel_patches](https://github.com/Bouteillepleine/kernel_patches), and [Bouteillepleine/NoMount-Suite](https://github.com/Bouteillepleine/NoMount-Suite) (GPLv2)
- **AnyKernel3:** [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) (GPLv3)

Full third-party notices are maintained in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
