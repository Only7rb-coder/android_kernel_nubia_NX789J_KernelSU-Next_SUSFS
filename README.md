# Nubia RedMagic 10 Pro / 10S Pro (`NX789J` / `NX789S`) — Android 15/16 GKI 6.6 Kernel (KernelSU-Next + SUSFS + NoMount)

Reproducible Pure AOSP **Android 15/16 GKI 2.0 (`android15-6.6`)** kernel builder, hardening patchset, strict zero-drift KMI/ABI verification gate, slot-aware AnyKernel3 packager, and GitHub Actions CI/CD pipeline for the **Nubia RedMagic 10 Pro / 10S Pro (`NX789J` / `NX789S`, Qualcomm Snapdragon 8 Elite `SM8750`, platform `sun`, board `aston`)**.

> **Project Status: `Experimental` / `Building` (CI Verified, Untested on Physical Hardware)**
>
> - **Compilation & Zero-Drift ABI Gate:** Automated in GitHub Actions with strict 0-mismatch, 0-missing-symbol KMI verification against `android/abi_gki_aarch64.stg` (enforced both during build and again before release publishing).
> - **Physical Hardware Testing:** **Not yet tested on physical NX789J hardware.** Keep builds labeled **Experimental** (never `Stable`) until on-device boot and hardware subsystem validation are completed.

---

## 1. Device & Audited Component Overview

All pinned component commits are maintained centrally in [`config/targets.json`](config/targets.json) (audited `2026-12-19`) and consumed directly by `scripts/build.sh` and `scripts/verify.sh`.

| Property | Verified Specification |
|---|---|
| **Device** | Nubia RedMagic 10 Pro (`NX789J`) & RedMagic 10 Pro+ / 10S Pro (`NX789S`) sharing `SM8750` GKI 6.6 |
| **SoC / Platform / Board** | Qualcomm Snapdragon 8 Elite (`SM8750`) / `sun` / `aston` |
| **Architecture & Page Size** | `arm64` (`aarch64`), **4K pages** (`CONFIG_ARM64_4K_PAGES=y`) |
| **GKI Family & Build System** | `android15-6.6`, Google **Kleaf** (`tools/bazel`, Android Clang + **ThinLTO** `CONFIG_LTO_CLANG_THIN=y`) |
| **Default Baseline (`2025-07`)** | `6.6.92-android15-8-g3637f4904cf5-ab13944661-4k` (`android15-6.6-2025-07_r10`, RedMagicOS 11 / Android 16 stock) |
| **Alternate Baseline (`2024-11`)** | `6.6.56-android15-8-g38447e018c92-ab12829524-4k` (`android15-6.6-2024-11_r7`, RedMagicOS 10 / Android 15 stock) |
| **KernelSU-Next** | `pershoot/KernelSU-Next` `dev-susfs` commit `ca03c0f9b08dbf74694f3f5480bb39c9df3c43f2` (upstream `dev` `637c18ba359e`, post-`v3.4.2` with `TIF_SYSCALL_TRACEPOINT` separation; default UAPI `v5` for Manager `v3.4.2`, configurable `5`/`6`/`7`/`upstream`) |
| **SUSFS** | `simonpunk/susfs4ksu` `gki-android15-6.6` commit `5391c3b97e52e2b3554893cec6ee57f9f921dd61` (`v2.4.0` + expanded kallsyms symbol list) + `pershoot/susfs4ksu` coexistence commits `6387756d` & `161c058f` |
| **NoMount (Prism VFS)** | `Bouteillepleine/NoMount-Suite` tag `v1.3.222` commit `903d84f8428ea13c15426a49c6c4a4bff13eb7a7` (hookless engine `v1.36.14`, `CONFIG_NOMOUNT=y` in `ksun-susfs-nomount`) |
| **Kernel Cloaks & 6.6 CVEs** | `Bouteillepleine/kernel_patches` commit `325ec1a70eca971a9d48cff97c07e46d1296450e` (`_hook` + `_pathhide` + `_ghost`, 6.6 CVE backports, `seq_lseek` NULL guard) + `setprocattr` timing equalisation + v2 `/proc/kallsyms` filtering |
| **AnyKernel3** | `osm0sis/AnyKernel3` commit `41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1` (`2026-10-27`) with native ARM64 `aarch64` tools and `PATCH_VBMETA_FLAG=0` |
| **Boot Partition Layout** | A/B (`boot_a`/`boot_b`), Header v4, 96 MiB (`100663296` bytes), uncompressed ARM64 `Image`, `ramdisk_size=0` |
| **License** | GNU General Public License v2.0 (`LICENSE`) |

### Why Pure AOSP GKI 6.6 Instead of ZTE's Incomplete OEM Tarball?

ZTE's published open-source package for `NX789S` on `opensource.ztedevices.com` omits 28 out-of-tree/proprietary kernel modules out of the 375 `.ko` modules present on stock firmware (including `qca_cld3_peach*`, `cnss2`, `rmnet_*`, `frpc_adsprpc`, `ipclite`, `msm_eva`, `qbt_handler`, `spcom`, `smem_mailbox`, `ftmmod`, and `gpio_keys_nubia`). Under Android GKI 2.0, all Qualcomm and Nubia hardware drivers live as loadable vendor modules in `vendor_boot` and `vendor_dlkm` and bind to the core kernel strictly through the **GKI KMI (Kernel Module Interface)** symbol table and CRC versions. Building Pure AOSP `android15-6.6` from the exact stock release tag (`android15-6.6-2025-07_r10` or `android15-6.6-2024-11_r7`) and enforcing a **zero-drift ABI gate** ensures every stock vendor module sees identical exported symbol CRCs.

---

## 2. Version Matching Table (`uname -r` -> Build Selection)

Before flashing, check your stock kernel version with `adb shell uname -r` and pick the matching target and variant:

| Stock `adb shell uname -r` | Stock Firmware | Target (`--patch-level`) | Kernel Version | Artifact Prefix |
|---|---|---|---|---|
| `6.6.92-android15-8-g3637f4904cf5-...-4k` | RedMagicOS 11 (Android 16) | `2025-07` (`r10`, default) | `6.6.92` | `*_Android15_6.6.92_*` |
| `6.6.56-android15-8-g38447e018c92-...-4k` | RedMagicOS 10 (Android 15) | `2024-11` (`r7`) | `6.6.56` | `*_Android15_6.6.56_*` |
| Newer `6.6.x-android15-8-...-4k` (experimental) | Future RMOS 11 OTA | `2025-10` .. `2026-10` (`6.6.143`) / `lts` (`6.6.165`) | `6.6.102` .. `6.6.165` | `*_Android15_6.6.<sublevel>_*` |

### Build Variants (`--variant`)

| Variant | Artifact Suffix | Included Stack | Recommended Use |
|---|---|---|---|
| `ksun-susfs-nomount` *(default)* | `KSUN_SUSFS_NOMOUNT` | KernelSU-Next + SUSFS `v2.4.0` + NoMount Prism VFS (`v1.36.14`) + `_hook` / `_pathhide` / `_ghost` + v2 kallsyms filter | Mountless module redirection (`00_NoMount-Module`) + full VFS/proc/SELinux hardening |
| `ksun-susfs` | `KSUN_SUSFS` | KernelSU-Next + SUSFS `v2.4.0` + `setprocattr` timing equalisation + v2 kallsyms filter (no NoMount / no `_pathhide` / no `_ghost`) | Standard KernelSU-Next + SUSFS root stack with minimal VFS hooks |
| `vanilla` | `Vanilla` | Pure AOSP GKI 6.6 + BBR + KMI-safe 6.6 CVE backports (no KSU / no SUSFS / no NoMount) | Clean control build for diagnosing hardware or vendor-module regressions |

---

## 3. Key Features & Hardening

- **KernelSU-Next Built-In (Inline Hooks):** Deterministic `KSU_VERSION` pinning (fixed unquoted `KSU_VERSION_TAG` macro), configurable UAPI version (`5` by default for released Manager `v3.4.2`, or `6` / `7` / `upstream`), and lock-safe Android seccomp filter preservation (keeps `SECCOMP_MODE_FILTER` intact while whitelisting root-tool and modern Linux mount API syscalls under `sighand->siglock`).
- **SUSFS `v2.4.0` (`gki-android15-6.6`):** Reconciled deterministically via `apply_susfs_kernel.sh` with 7 guard-site assertions, release logging silenced (`# CONFIG_KSU_SUSFS_ENABLE_LOG is not set`), and dead Samsung RKP/KDP/DEFEX Kconfigs disabled on SM8750.
- **NoMount Hookless Prism VFS + Zero-Drift Cloaks (`ksun-susfs-nomount`):** Mountless VFS redirection (`fs/nomount.c`, `CONFIG_NOMOUNT=y`) paired with RCU-hardened `_pathhide` (`fs/pathhide.c`), RCU-hardened `_ghost` (`fs/proc/ghost.c`), `_hook` SELinux policy/audit masking, and `patches/hide_nomount_kallsyms.py` v2 stripping all NoMount, `ph_*`, `gh_rule_*`, `_hook`, and NX789J hardening symbols from `/proc/kallsyms`.
- **Memory-Safety, Concurrency & Security Hardening (`patches/harden_kernel.py` + 6.6 CVEs):**
  - Version-aware `fsnotify_mark` slab-leak fix and `watch_one_dir()` error cleanup in `fs/susfs.c` (supports both `susfs_fsnotify_group` and legacy `g`).
  - Paired `smp_store_release` / `smp_load_acquire` + NULL guard on lazy `fake_cmdline_or_bootconfig` allocation, `down_read(&uts_sem)` snapshots in `susfs_set_uname()` and `ksu_handle_toolkit_reboot()`, and `.bss` hash-table sizing saving ~744 KiB RAM.
  - Lockless RCU snapshots in `_pathhide` and `_ghost`, NULL-checked `selinux_mask_dirty_edges()` across both standard and SUSFS `security_compute_av_user()` paths, and `common/seq_lseek_null_guard.patch` + 6.6 CVE security backports.
- **Hardened Zero-Drift KMI / ABI Gate (`scripts/abi_gate.sh`):**
  - Prioritizes canonical `common/android/abi_gki_aarch64.stg`, enforces a minimum KMI symbol floor (`>= 5000` symbols; stock `android15-6.6` exports `8,971` symbols) to eliminate silent 0-symbol false passes, detects conflicting duplicate CRCs, and hard-fails on **any** missing symbol (`missing > 0`), **any** CRC mismatch (`drifted > 0`), or **any** Kleaf KMI violation.
  - Emits both `abi-gate.txt` and machine-readable `abi-gate.json`, and is re-asserted in GitHub Actions before any release is published.

---

## 4. Repository Structure

```text
.
├── .github/workflows/build.yml   # CI/CD (PR static check -> 2D matrix Kleaf build + ABI gate -> gated pre-release)
├── anykernel3/                   # Slot-aware AnyKernel3 packager (PATCH_VBMETA_FLAG=0, verified backup, ARM64 tools)
├── config/
│   ├── targets.json              # Single source of truth: NX789J specs, audited commit pins, variants & GKI targets
│   ├── nx789j_gki.fragment       # Zero-drift base GKI Kconfig fragment (4K, BBR, OverlayFS, kallsyms)
│   ├── ksun_susfs.fragment       # KernelSU-Next + SUSFS v2.4.0 Kconfig fragment
│   └── nomount.fragment          # NoMount Prism VFS Kconfig fragment (ksun-susfs-nomount only)
├── docs/
│   ├── ARCHITECTURE.md           # GKI 2.0, KMI/ABI contract, and SM8750 partition layout
│   ├── BUILD.md                  # Local and GitHub Actions build instructions
│   ├── FLASHING_AND_RECOVERY.md  # Version matching, flashing, backup, and exact fastboot recovery guide
│   └── SUSFS_NOTES.md            # Transparent SUSFS/NoMount scope, KMI safety, and responsible-use boundaries
├── patches/                      # Deterministic, idempotent Python patch & hardening helpers + README
├── scripts/
│   ├── setup.sh                  # Host tool verification & AOSP GKI 6.6 manifest sync
│   ├── build.sh                  # End-to-end sync, patch, Kleaf ThinLTO compile, verify & package
│   ├── clean.sh                  # Path-guarded cleanup of dist/ and optional work/
│   ├── package.sh                # Dynamic AnyKernel3 ZIP + Image.gz + 96 MiB AVB v4 boot.img + SHA256SUMS.txt
│   ├── verify.sh                 # Static schema/syntax/parity validator & post-build kernel/ABI suite
│   ├── abi_gate.sh               # Strict zero-drift Module.symvers vs abi_gki_aarch64.stg CRC gate
│   └── mkbootimg_v4.py           # Pure GKI Header v4 boot.img builder with 96 MiB overflow guard
├── CHANGELOG.md
├── LICENSE                       # GNU GPLv2
└── THIRD_PARTY_NOTICES.md        # Upstream licenses, copyrights, and attributions
```

---

## 5. Partition Architecture & Critical Safety Warnings

| Partition | Size | Role | Touched by This Kernel? |
|---|---:|---|---|
| `boot_a` / `boot_b` | 96 MiB (`100663296` B) | Header v4, uncompressed ARM64 GKI `Image`, `ramdisk_size=0` | **Yes (Target)** |
| `init_boot_a` / `init_boot_b` | 8 MiB (`8388608` B) | Generic Android first-stage ramdisk | **No — Do NOT overwrite** |
| `vendor_boot_a` / `vendor_boot_b` | 96 MiB (`100663296` B) | DTB, vendor ramdisk, cmdline, bootconfig, early `.ko` modules | **No — Do NOT overwrite** |
| `dtbo_a` / `dtbo_b` | 18 MiB (`18874368` B) | Device Tree Overlays | **No — Do NOT overwrite** |
| `recovery_a` / `recovery_b` | 100 MiB (`104857600` B) | Recovery image | **No — Do NOT overwrite** |

1. **Unlocked Bootloader Required:** Flashing custom kernels requires an unlocked bootloader (which wipes userdata on unlock).
2. **Back Up Stock `boot_a` and `boot_b` to a PC First:** Never rely solely on on-device backups.
3. **NEVER Disable `vbmeta` Verity via `fastboot` on NX789J:** Running `fastboot flash vbmeta --disable-verity --disable-verification` causes a documented bootloader loop on RedMagic 10 Pro. Our AnyKernel3 script explicitly enforces `PATCH_VBMETA_FLAG=0`.
4. **Match Your Stock Kernel Baseline:** Check `adb shell uname -r` and flash the exact matching baseline (`6.6.92` for RMOS 11, `6.6.56` for RMOS 10).

---

## 6. Building from Source

```bash
# 1. Static validation (schema, pinned SHAs, Kconfig fragments, CI parity, shell/Python syntax, ARM64 tools)
./scripts/verify.sh --static

# 2. Default build: RedMagicOS 11 baseline (6.6.92 / 2025-07_r10), full KSUN + SUSFS + NoMount stack
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant ksun-susfs-nomount

# 3. NoMount-free build: RedMagicOS 11 baseline with KernelSU-Next + SUSFS only
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant ksun-susfs

# 4. RedMagicOS 10 baseline (6.6.56 / 2024-11_r7)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs-nomount

# 5. Clean outputs (add --all to also remove ./work)
./scripts/clean.sh
```

In GitHub Actions, trigger **Actions -> Build NX789J GKI 6.6 Kernel -> Run workflow** to build any single target or `both-stock` (`2025-07` + `2024-11`) across `ksun-susfs-nomount`, `ksun-susfs`, `vanilla`, `all-ksun`, or `all`. See [`docs/BUILD.md`](docs/BUILD.md).

---

## 7. Flashing & Recovery Quick Reference

Full step-by-step instructions are in [`docs/FLASHING_AND_RECOVERY.md`](docs/FLASHING_AND_RECOVERY.md).

1. Verify checksums: `sha256sum -c SHA256SUMS.txt`
2. Flash `AK3_NX789J_Android15_6.6.*_KSUN_SUSFS_NOMOUNT.zip` (or `*_KSUN_SUSFS.zip`) via custom recovery or Kernel Flasher. `anykernel.sh` enforces `6.6.*`, checks free space (>= 100 MiB) and image size before backing up your active stock `boot` partition, keeps `PATCH_VBMETA_FLAG=0`, and replaces only `Image`.
3. **Fastboot Recovery (if bootloop occurs):**
   ```bash
   fastboot getvar current-slot
   fastboot flash boot_a stock_boot_a.img   # or boot_b matching current-slot
   fastboot reboot
   # Alternative if the inactive slot still holds intact stock firmware:
   # fastboot --set-active=other && fastboot reboot
   ```

---

## 8. Validation & Hardware Testing Status

| Check / Subsystem | Status | Notes |
|---|---|---|
| Static repo, schema, Kconfig & CI parity (`verify.sh --static`) | Verified | Enforced on every PR, push, and local build |
| Patch & hardening dry-run + idempotency across `ksun-susfs-nomount` & `ksun-susfs` | Verified | Tested against exact pinned upstream trees |
| Clean Kleaf ThinLTO compilation (`//common:kernel_aarch64`) | CI Verified | Automated in `.github/workflows/build.yml` |
| Strict zero-drift KMI/ABI gate (`scripts/abi_gate.sh`) | Verified | 0 missing symbols, 0 CRC mismatches, >= 5000 symbol floor, duplicate CRC check |
| Physical NX789J / NX789S Boot & Subsystems (Wi-Fi/BT/Cellular/Audio/Camera/FP/GPU/Fan) | **Untested** | Requires physical RedMagic 10 Pro hardware validation |

---

## 9. Responsible Use & Credits

SUSFS and NoMount are integrated strictly as open-source Linux VFS and root-environment management subsystems for kernel engineering on user-owned hardware. This repository does **not** document, support, or endorse workflows for bypassing third-party application security, anti-cheat, banking protections, DRM, or platform device-integrity enforcement.

- **Linux Kernel & AOSP GKI (`android15-6.6`):** Linux contributors & Google AOSP (GPLv2)
- **KernelSU-Next:** [KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next) & [pershoot](https://github.com/pershoot/KernelSU-Next) (GPLv2)
- **SUSFS:** [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) (GPLv2)
- **NoMount & Kernel Cloaks:** [Bouteillepleine/NoMount-Suite](https://github.com/Bouteillepleine/NoMount-Suite) & [Bouteillepleine/kernel_patches](https://github.com/Bouteillepleine/kernel_patches) (GPLv2)
- **GKI Patch & Verification Utilities:** Inspired by [WildKernels/GKI_KernelSU_SUSFS](https://github.com/WildKernels/GKI_KernelSU_SUSFS)
- **AnyKernel3:** [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) (GPLv3)

Full third-party notices are maintained in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
