# NX789J Kernel Architecture (`android15-6.6` GKI 2.0)

## Hardware & Platform Summary

- **Model:** Nubia RedMagic 10 Pro (`NX789J`; sibling `NX789S`)
- **SoC:** Qualcomm Snapdragon 8 Elite (`SM8750`)
- **Platform / Board:** `sun` / `aston`
- **CPU / Memory Page Size:** ARM64 (`aarch64`), 4 KiB pages (`CONFIG_ARM64_4K_PAGES=y`)

## GKI 2.0 Separation of Concerns

Under Android 15/16 GKI 2.0 on `SM8750`:

1. **`boot_a` / `boot_b` (96 MiB, Header v4):** Contains only the uncompressed ARM64 core Linux kernel `Image` with `ramdisk_size = 0` and empty command line.
2. **`init_boot_a` / `init_boot_b` (8 MiB, Header v4):** Contains the generic Android first-stage ramdisk.
3. **`vendor_boot_a` / `vendor_boot_b` (96 MiB, Header v4):** Contains the device tree blob (`DTB`), vendor ramdisk, kernel cmdline, `bootconfig`, and early-boot Qualcomm/Nubia `.ko` modules.
4. **`vendor_dlkm` / `system_dlkm` (inside 16 GiB `super`):** Contains remaining Qualcomm/Nubia hardware driver modules (WLAN `qca_cld3_peach*`, audio, camera, GPU KGSL, charging/cooling fan, Nubia Red Core / triggers, fingerprint).

## Zero-Drift KMI / ABI Contract

Every vendor `.ko` module checks the `MODVERSIONS` CRC of every kernel symbol it imports against the running kernel. Any Kconfig option or source patch that changes the layout of an exported kernel struct (for example, enabling `CONFIG_FANOTIFY`, which alters `struct user_namespace` and `struct fsnotify_group`) causes CRC drift and breaks stock vendor module loading at boot.

To enforce this contract deterministically:
- `config/nx789j_gki.fragment` enables only verified KMI-safe options (`CONFIG_OVERLAY_FS`, `CONFIG_TMPFS_XATTR`, `CONFIG_TMPFS_POSIX_ACL`, `CONFIG_KALLSYMS`, `CONFIG_KALLSYMS_ALL`, `CONFIG_SECURITY_DMESG_RESTRICT`, `CONFIG_BPF_UNPRIV_DEFAULT_OFF`).
- `scripts/abi_gate.sh` compares all exported symbols in `bazel-bin/common/kernel_aarch64/Module.symvers` against `common/android/abi_gki_aarch64.stg` and fails the build if even a single symbol is missing or has a mismatched CRC.
