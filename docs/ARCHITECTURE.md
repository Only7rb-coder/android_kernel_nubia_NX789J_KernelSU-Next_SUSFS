# NX789J Kernel Architecture (`android15-6.6` GKI 2.0)

## Hardware & Platform Summary

- **Model:** Nubia RedMagic 10 Pro (`NX789J`; sibling `NX789S` / 10 Pro+ / 10S Pro)
- **SoC:** Qualcomm Snapdragon 8 Elite (`SM8750`)
- **Platform / Board:** `sun` / `aston`
- **CPU / Memory Page Size:** ARM64 (`aarch64`, 64-bit-only userspace/tools), 4 KiB pages (`CONFIG_ARM64_4K_PAGES=y`)

## GKI 2.0 Separation of Concerns

Under Android 15/16 GKI 2.0 on `SM8750`:

1. **`boot_a` / `boot_b` (96 MiB = `100663296` bytes, Header v4):** Contains only the uncompressed ARM64 core Linux kernel `Image` with `ramdisk_size = 0` and empty command line, terminated with an AVB hash footer carrying OS version (`16` for RMOS 11, `15` for RMOS 10) and security patch level.
2. **`init_boot_a` / `init_boot_b` (8 MiB, Header v4):** Contains the generic Android first-stage ramdisk. Never modified by this kernel.
3. **`vendor_boot_a` / `vendor_boot_b` (96 MiB, Header v4):** Contains the device tree blob (`DTB`), vendor ramdisk, kernel cmdline, `bootconfig`, and early-boot Qualcomm/Nubia `.ko` modules. Never modified by this kernel.
4. **`vendor_dlkm` / `system_dlkm` (inside 16 GiB `super`):** Contains remaining Qualcomm/Nubia hardware driver modules (WLAN `qca_cld3_peach*`, audio, camera, GPU KGSL, charging/cooling fan, Nubia Red Core / shoulder triggers, fingerprint).

## Modular Kconfig Fragments

Build variants layer declarative, verified KMI-safe Kconfig fragments via `patches/append_fragment.py` and verify every resolved option post-build via `patches/verify_fragment.py`:

- `config/nx789j_gki.fragment` *(all variants)*: `CONFIG_OVERLAY_FS=y`, `CONFIG_TMPFS_XATTR=y`, `CONFIG_TMPFS_POSIX_ACL=y`, `CONFIG_KALLSYMS=y`, `CONFIG_KALLSYMS_ALL=y`, `CONFIG_SECURITY_DMESG_RESTRICT=y`, `CONFIG_DEFAULT_BBR=y`, `CONFIG_DEFAULT_TCP_CONG="bbr"`.
- `config/ksun_susfs.fragment` *(`ksun-susfs` and `ksun-susfs-nomount`)*: `CONFIG_KSU=y`, `# CONFIG_KSU_DEBUG is not set`, `CONFIG_KSU_SUSFS=y` with all core SUSFS features enabled, `# CONFIG_KSU_SUSFS_ENABLE_LOG is not set`, `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y`, and all four unused `CONFIG_KSU_SAMSUNG_*` options explicitly disabled.
- `config/nomount.fragment` *(`ksun-susfs-nomount` only)*: `CONFIG_NOMOUNT=y` (companion cloaks `_pathhide`, `_ghost`, `_hook` compile via `obj-y` with zero extra Kconfig symbols).

## Zero-Drift KMI / ABI Contract

Every vendor `.ko` module checks the `MODVERSIONS` CRC of every kernel symbol it imports against the running kernel. Any Kconfig option or source patch that alters the layout of an exported kernel struct (for example, enabling `CONFIG_FANOTIFY`, which changes `struct user_namespace` and `struct fsnotify_group`) causes CRC drift and breaks stock vendor module loading at boot.

To enforce this contract deterministically:

1. **Zero Struct Changes:** Neither KernelSU-Next, SUSFS, NoMount, `_pathhide`, `_ghost`, `_hook`, nor our hardening/CVE patches alter any exported GKI struct layout.
2. **Strict Post-Build ABI Gate (`scripts/abi_gate.sh`):**
   - Resolves the canonical in-tree `common/android/abi_gki_aarch64.stg` (8,971 defined symbols on `android15-6.6-2025-07_r10`).
   - Enforces a minimum KMI symbol sanity floor (`>= 5000` symbols) on both `.stg` and `Module.symvers` so an empty or broken parse can never silently pass.
   - Detects any duplicate symbol definitions with conflicting CRCs.
   - Hard-fails on **any** missing stock KMI symbol (`missing > 0`), **any** CRC mismatch (`drifted > 0`), or **any** Kleaf `kmi_symbol_list_violations_checked` violation.
   - Outputs both `build-reports/abi-gate.txt` and `build-reports/abi-gate.json`.
3. **CI Release Gate:** The GitHub Actions `release` job re-verifies every built `abi-gate.txt` (`Status : PASSED`, `Missing symbols: 0`, `CRC mismatches : 0`) before publishing any GitHub Pre-release.
