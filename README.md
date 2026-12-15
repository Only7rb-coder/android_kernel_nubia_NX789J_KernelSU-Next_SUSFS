# Nubia RedMagic 10 Pro (`NX789J`) — Android 15/16 GKI 6.6 Kernel (KernelSU-Next + SUSFS + NoMount)

Reproducible Pure AOSP **Android 15/16 GKI 2.0 (`android15-6.6`)** kernel builder, patchset, strict zero-drift KMI/ABI verification gate, AnyKernel3 flashable packager, and GitHub Actions CI/CD pipeline for the **Nubia RedMagic 10 Pro (`NX789J` / `NX789S`, Qualcomm Snapdragon 8 Elite `SM8750`, platform `sun`, board `aston`)**.

> **Project Status: `Experimental` / `Building` (CI Verified, Untested on Physical Hardware)**
>
> - **Compilation & ABI Gate:** Automated in GitHub Actions with strict 0-mismatch KMI verification against `android/abi_gki_aarch64.stg`.
> - **Physical Hardware Testing:** **Not yet tested on physical NX789J hardware.** This kernel is intentionally labeled **Experimental** (never `Stable`) until on-device boot and hardware subsystem validation are completed.

---

## 1. Device & Kernel Overview

| Property | Verified Specification |
|---|---|
| **Device** | Nubia RedMagic 10 Pro (`NX789J`; also covers `NX789S` / 10 Pro+ / 10S Pro sharing `SM8750` GKI 6.6) |
| **SoC / Platform / Board** | Qualcomm Snapdragon 8 Elite (`SM8750`) / `sun` / `aston` |
| **Architecture & Page Size** | `arm64` (`aarch64`), **4K pages** (`CONFIG_ARM64_4K_PAGES=y`) |
| **GKI Family & Build System** | `android15-6.6`, Google **Kleaf** (`tools/bazel`, Clang + ThinLTO) |
| **Default Baseline (`2025-07`)** | `6.6.92-android15-8-g3637f4904cf5-ab13944661-4k` (`android15-6.6-2025-07_r10`, RedMagicOS 11 / Android 16 stock) |
| **Alternate Baseline (`2024-11`)** | `6.6.56-android15-8-g38447e018c92-ab12829524-4k` (`android15-6.6-2024-11_r7`, RedMagicOS 10 / Android 15 stock) |
| **KernelSU-Next** | `pershoot/KernelSU-Next` `dev-susfs` commit `9629ddc1f9575f8bf3e46608e6228ca161b0ded4` (upstream `KernelSU-Next/KernelSU-Next` `dev` post-`v3.4.2`, default UAPI `v5` for released Manager `v3.4.2`) |
| **SUSFS** | `simonpunk/susfs4ksu` `gki-android15-6.6` commit `d04eb3aea3afe4e56863b5e6d4cdc25eca935e3e` (`v2.4.0`) + `pershoot/susfs4ksu` coexistence commits `6387756d` & `161c058f` |
| **NoMount (Prism VFS)** | `Bouteillepleine/NoMount-Suite` commit `1815a8cc434b1142020941fcdd78f0fcd9471036` (hookless engine `v1.36.14`, `CONFIG_NOMOUNT=y`) |
| **Kernel Hiding Cloaks** | `Bouteillepleine/kernel_patches` commit `51bf2d986a7ebe20004ad06ef9570de8861da533` (`_hook` + `_pathhide` + `_ghost`, zero KMI/ABI drift) + `setprocattr` timing equalisation + extended `/proc/kallsyms` filtering |
| **Boot Partition Layout** | A/B (`boot_a`/`boot_b`), Header v4, 96 MiB (`100663296` bytes), uncompressed ARM64 `Image`, no ramdisk |
| **License** | GNU General Public License v2.0 (`LICENSE`) |

### Why Pure AOSP GKI 6.6 Instead of ZTE's Incomplete OEM Tarball?

ZTE's published open-source package for `NX789S` on `opensource.ztedevices.com` omits 28 out-of-tree/proprietary kernel modules out of the 375 `.ko` modules present on stock firmware (including `qca_cld3_peach*`, `cnss2`, `rmnet_*`, `frpc_adsprpc`, `ipclite`, `msm_eva`, `qbt_handler`, `spcom`, `smem_mailbox`, `ftmmod`, and `gpio_keys_nubia`). Under Android GKI 2.0, all Qualcomm/Nubia hardware drivers live as loadable vendor modules in `vendor_boot` and `vendor_dlkm` and bind to the core kernel strictly through the **GKI KMI (Kernel Module Interface)** symbol table and CRC versions. Building Pure AOSP `android15-6.6` from the exact stock release tag (`android15-6.6-2025-07_r10` or `android15-6.6-2024-11_r7`) and enforcing a **zero-drift ABI gate** guarantees every stock vendor module sees identical exported symbol CRCs.

---

## 2. Features & Modifications

- **Exact Stock GKI Baselines:** Auto-pins `android15-6.6-2025-07_r10` (`6.6.92`) for RedMagicOS 11 and `android15-6.6-2024-11_r7` (`6.6.56`) for RedMagicOS 10, with optional newer quarterly (`2025-10` through `2026-10`) and `lts` targets in `config/targets.json`.
- **KernelSU-Next (Built-in GKI 2.0):** Compiled directly into the kernel image (`CONFIG_KSU=y`) using inline hooks with deterministic `KSU_VERSION` pinning and configurable UAPI version (`5` by default for compatibility with released KernelSU-Next Manager `v3.4.2`, or `upstream` for `dev` managers).
- **SUSFS `v2.4.0` (`gki-android15-6.6`):** Integrated from `simonpunk/susfs4ksu` with transparent Kconfig selection (`config/ksun_susfs.fragment`) and version-specific context adapters (`patches/`). See [`docs/SUSFS_NOTES.md`](docs/SUSFS_NOTES.md) for full technical scope and responsible-use boundaries.
- **NoMount Hookless Prism VFS (`CONFIG_NOMOUNT=y`):** Mountless kernel VFS path redirection (`fs/nomount.c`) with `vfs_map_meta_override`, `nm_inode_hidden_from_caller`, `FIONREAD`/`FIOQSIZE`, flock EOF, and open-gate hooks. Pair with `00_NoMount-Module` from [`Bouteillepleine/NoMount-Suite`](https://github.com/Bouteillepleine/NoMount-Suite/releases).
- **Zero-KMI-Drift Kernel Hiding Stack (`_hook` + `_pathhide` + `_ghost` + `kallsyms`):**
  - `_pathhide` (`fs/pathhide.c`): Masks hidden library mappings from `maps`, `smaps`, `smaps_rollup`, `numa_maps`, `map_files`, `pagemap`, `mincore(2)`, and `VmSize`/`VmPeak`/`statm` accounting.
  - `_ghost` (`fs/proc/ghost.c`): Existence cloak across `statx`, `statfs`, `access`, `open`, `O_PATH`, `ENOTDIR` lookup, `linkat`/`renameat2`/`unlinkat`, `readlinkat`, `truncate`/`utimes`/`chmod`/`chown`, all 4 `xattr` syscalls, `mountinfo`/`mounts`/`mountstats`, UNIX sockets, `getpriority`/`setpriority`, and `TracerPid`.
  - `_hook` + `patches/equalise_setprocattr_pershoot.py`: Masks dirty SELinux policy edges, filters UID-gated AVC audits, and equalises `selinuxfs` poison-input and `/proc/self/attr/current` parse timing across both `pershoot/KernelSU-Next` and SUSFS `hooks.c`.
  - `patches/hide_nomount_kallsyms.py`: Strips NoMount, `_pathhide`, `_ghost`, and `_hook` symbols from `/proc/kallsyms` at compile time without modifying KMI symbol exports.
- **Memory-Safety & Concurrency Fixes (`patches/harden_kernel.py`):**
  - Fixes `fsnotify_mark` slab leak and `watch_one_dir()` error-path group cleanup in `fs/susfs.c`.
  - Fixes `uts_sem` locking race in `ksu_handle_toolkit_reboot()` and guards negative errno `fd` close in `ksu_install_fd_tw_func()` in KernelSU-Next `supercall.c`.
- **Strict Zero-Drift KMI / ABI Gate (`scripts/abi_gate.sh`):** Extracts every symbol CRC from `Module.symvers` and verifies **0 missing symbols** and **0 CRC mismatches** against the in-tree `android/abi_gki_aarch64.stg` (plus Kleaf's `kmi_symbol_list_violations_checked` check) before packaging.
- **Device-Guarded Scripts:** `scripts/setup.sh`, `scripts/build.sh`, `scripts/clean.sh`, `scripts/package.sh`, and `scripts/verify.sh` verify target identity (`NX789J` / `android15-6.6` / 4K pages) and reject mismatched device configurations.

---

## 3. Repository Structure

```text
.
├── .github/workflows/build.yml   # Independent CI/CD (static verify -> Kleaf build + ABI gate -> pre-release)
├── anykernel3/                   # Slot-aware AnyKernel3 packager with automatic stock boot backup
├── config/
│   ├── targets.json              # Verified NX789J device metadata & selectable android15-6.6 targets
│   ├── nx789j_gki.fragment       # Zero-drift base GKI Kconfig fragment
│   └── ksun_susfs.fragment       # KernelSU-Next + SUSFS Kconfig fragment
├── docs/
│   ├── ARCHITECTURE.md           # GKI 2.0, KMI/ABI, and SM8750 partition architecture
│   ├── BUILD.md                  # Local and GitHub Actions build instructions
│   ├── FLASHING_AND_RECOVERY.md  # Flashing, backup, and fastboot recovery guide
│   └── SUSFS_NOTES.md            # Transparent SUSFS architecture and responsible-use policy
├── patches/                      # Deterministic Python patch/compatibility helpers + README
├── scripts/
│   ├── setup.sh                  # Host tool verification & AOSP GKI 6.6 manifest sync
│   ├── build.sh                  # End-to-end sync, patch, Kleaf compile, verify & package
│   ├── clean.sh                  # Safe cleanup of dist/ and optional work/
│   ├── package.sh                # AnyKernel3 ZIP + Image.gz + AVB v4 boot.img + SHA256SUMS.txt
│   ├── verify.sh                 # Static validation & post-build kernel/ABI checks
│   ├── abi_gate.sh               # Zero-drift Module.symvers vs abi_gki_aarch64.stg CRC verifier
│   └── mkbootimg_v4.py           # Pure GKI Header v4 boot.img builder
├── CHANGELOG.md
├── LICENSE                       # GNU GPLv2
└── THIRD_PARTY_NOTICES.md        # Upstream licenses, copyrights, and attributions
```

---

## 4. Partition Architecture & Safety Warnings

On RedMagic 10 Pro (`NX789J`), Android 15/16 GKI 2.0 separates boot components across dedicated A/B partitions. **Never conflate these partitions:**

| Partition | Size | Role | Touched by This Kernel? |
|---|---:|---|---|
| `boot_a` / `boot_b` | 96 MiB (`100663296` B) | Header v4, uncompressed ARM64 GKI `Image`, no ramdisk | **Yes (Target)** |
| `init_boot_a` / `init_boot_b` | 8 MiB (`8388608` B) | Generic Android first-stage ramdisk | **No — Do NOT overwrite** |
| `vendor_boot_a` / `vendor_boot_b` | 96 MiB (`100663296` B) | DTB, vendor ramdisk, cmdline, bootconfig, early `.ko` modules | **No — Do NOT overwrite** |
| `dtbo_a` / `dtbo_b` | 18 MiB (`18874368` B) | Device Tree Overlays | **No — Do NOT overwrite** |
| `recovery_a` / `recovery_b` | 100 MiB (`104857600` B) | Recovery image | **No — Do NOT overwrite** |

### Critical Warnings
1. **Unlocked Bootloader Required:** Flashing custom kernels requires an unlocked bootloader (which wipes userdata on unlock).
2. **Back Up Stock `boot_a` and `boot_b` First:** Always dump your stock `boot` image to a PC before flashing.
3. **Do NOT Disable `vbmeta` Verity via `fastboot` on NX789J:** Running `fastboot flash vbmeta --disable-verity --disable-verification` is documented to cause a bootloader loop on RedMagic 10 Pro (`NX789J`).
4. **Match Your Firmware Baseline:** Check `uname -r` on your device (`adb shell uname -r`) and pick the matching release (`2025-07` / `6.6.92` for RedMagicOS 11, or `2024-11` / `6.6.56` for RedMagicOS 10).

---

## 5. Building from Source

### Host Requirements (Linux x86_64)
- Ubuntu 22.04 / 24.04 (or equivalent Linux distribution)
- At least 16 GB RAM (or 8 GB RAM + 16 GB swap for ThinLTO linking) and 60 GB free disk space
- Packages: `bc bison build-essential curl flex git jq libelf-dev libssl-dev lz4 perl python3 zip`

### Quick Local Build
```bash
# 1. Verify repository syntax and target configuration
./scripts/verify.sh --static

# 2. Build RedMagicOS 11 baseline (6.6.92 / android15-6.6-2025-07_r10) with KernelSU-Next + SUSFS
./scripts/build.sh --device NX789J --patch-level 2025-07 --variant ksun-susfs

# Optional: Build RedMagicOS 10 baseline (6.6.56 / android15-6.6-2024-11_r7)
./scripts/build.sh --device NX789J --patch-level 2024-11 --variant ksun-susfs

# Clean outputs (add --all to also remove ./work)
./scripts/clean.sh
```

### GitHub Actions Build
Trigger **Actions -> Build NX789J GKI 6.6 Kernel (KernelSU-Next + SUSFS) -> Run workflow** to build any supported `android15-6.6` target (`2025-07`, `2024-11`, quarterly updates, or `lts`) in `ksun-susfs`, `vanilla`, or `both` variants. See [`docs/BUILD.md`](docs/BUILD.md) for all options.

---

## 6. Flashing & Recovery

Detailed instructions are in [`docs/FLASHING_AND_RECOVERY.md`](docs/FLASHING_AND_RECOVERY.md).

**Recommended (AnyKernel3 ZIP):**
1. Verify the downloaded artifact against `SHA256SUMS.txt`.
2. Flash `AK3_NX789J_Android15_6.6.*_KSUN_SUSFS.zip` via custom recovery (TWRP / OrangeFox) or Kernel Flasher / Horizon Kernel Flasher. The installer verifies `6.6.*`, backs up your active stock `boot` partition automatically, and replaces only the kernel `Image`.
3. Reboot and open **KernelSU-Next Manager**.

**Fastboot Recovery (if bootloop occurs):**
```bash
fastboot getvar current-slot
fastboot flash boot_a stock_boot_a.img   # or boot_b matching current-slot
fastboot reboot
```

---

## 7. Validation & Hardware Testing Status

| Check / Subsystem | Status | Notes |
|---|---|---|
| Static script & config validation (`verify.sh --static`) | Verified | Enforced locally and in CI |
| Clean Kleaf ThinLTO compilation (`//common:kernel_aarch64`) | CI Verified | See GitHub Actions runs & Releases |
| Zero-drift KMI/ABI gate (`scripts/abi_gate.sh`) | CI Verified | 0 missing symbols, 0 CRC mismatches against `abi_gki_aarch64.stg` |
| Physical NX789J Boot | **Untested** | Requires physical RedMagic 10 Pro hardware |
| Wi-Fi / Bluetooth / Cellular / Audio / Camera / Fingerprint / GPU / Fan / Charging | **Untested** | Dependent on stock `vendor_boot`/`vendor_dlkm` `.ko` loading on hardware |

---

## 8. Known Limitations & Responsible Use

- **Hardware Testing Pending:** Do not treat pre-release builds as `Stable` until physical device boot and subsystem logs (`dmesg`, `lsmod`, `ksu` manager status) are verified.
- **No Proprietary Vendor Modules Built Here:** Vendor `.ko` drivers remain on your device's stock `vendor_boot` and `vendor_dlkm` partitions and are loaded dynamically via the preserved GKI KMI.
- **Transparent SUSFS Scope:** SUSFS is integrated strictly as an upstream kernel VFS/filesystem research and root-environment management subsystem. This repository does **not** document, endorse, or provide workflows for bypassing third-party application security, anti-cheat, banking protections, DRM, or device-integrity enforcement.

---

## 9. Credits & Licensing

- **Linux Kernel & AOSP GKI (`android15-6.6`):** Linux kernel contributors & Google Android Open Source Project (GPLv2)
- **KernelSU-Next:** [KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next) & [pershoot](https://github.com/pershoot/KernelSU-Next) (GPLv2)
- **SUSFS:** [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) (GPLv2)
- **NoMount & Kernel Cloak Stack:** [Bouteillepleine/NoMount-Suite](https://github.com/Bouteillepleine/NoMount-Suite) & [Bouteillepleine/kernel_patches](https://github.com/Bouteillepleine/kernel_patches) (GPLv2)
- **GKI Compatibility Helpers & ABI Gate Design:** Inspired by [WildKernels/GKI_KernelSU_SUSFS](https://github.com/WildKernels/GKI_KernelSU_SUSFS) and `Only7rb-coder/android_kernel_nubia_NX809J_KernelSU-Next_SUSFS`
- **AnyKernel3:** [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) (GPLv3)

Full third-party notices are maintained in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
