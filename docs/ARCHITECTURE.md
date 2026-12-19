# NX789J Kernel Architecture (`android15-6.6-2024-11_r7` / Exact `6.6.56` GKI 2.0)

## Hardware & Platform Summary

- **Model:** Nubia RedMagic 10 Pro (`NX789J`; sibling `NX789S` / 10 Pro+ / 10S Pro)
- **SoC:** Qualcomm Snapdragon 8 Elite (`SM8750`)
- **Platform / Board:** `sun` / `aston`
- **CPU / Memory Page Size:** ARM64 (`aarch64`, 64-bit-only userspace/tools), 4 KiB pages (`CONFIG_ARM64_4K_PAGES=y`)
- **Locked GKI Baseline:** `6.6.56-android15-8-g38447e018c92-ab12829524-4k` (`android15-6.6-2024-11_r7`, RedMagicOS 10 / Android 15)

## GKI 2.0 Separation of Concerns & Why Exact Sublevel Matching Matters

Under Android 15 GKI 2.0 on `SM8750`:

1. **`boot_a` / `boot_b` (96 MiB = `100663296` bytes, Header v4):** Contains only the uncompressed ARM64 core Linux kernel `Image` with `ramdisk_size = 0` and empty command line, terminated with an AVB hash footer (`os_version = 15`, patch level `2024-11`).
2. **`init_boot_a` / `init_boot_b` (8 MiB, Header v4):** Generic Android first-stage ramdisk. Never modified.
3. **`vendor_boot_a` / `vendor_boot_b` (96 MiB, Header v4):** DTB, vendor ramdisk, cmdline, `bootconfig`, and early Qualcomm/Nubia `.ko` modules compiled against **`6.6.56`**. Never modified.
4. **`vendor_dlkm` / `system_dlkm`:** Remaining Qualcomm/Nubia `.ko` drivers (`msm_drm`, `kgsl`, `qcom_rpmh`, `cnss2`, `qca_cld3_peach*`, `ipa`, `ufs_qcom`, audio, camera, fan, triggers, fingerprint).

While GKI KMI freezes exported symbol CRCs across `android15-6.6`, **internal runtime behavior** (s2idle sequencing, cgroup v2 freezer interactions, PSCI/RPMh idle states, DRM atomic power-down, and scheduler/binder wakeup rules) still evolves between `6.6.56` and `6.6.92`. Locking the core kernel strictly to **`6.6.56` (`android15-6.6-2024-11_r7`)** ensures exact behavioral parity with RedMagicOS 10's stock vendor modules during screen-off and deep sleep.

## Modular Kconfig Fragments

Build variants layer declarative, verified KMI-safe Kconfig fragments via `patches/append_fragment.py` and verify every resolved option post-build via `patches/verify_fragment.py`:

- `config/nx789j_gki.fragment` *(all variants)*: `CONFIG_OVERLAY_FS=y`, `CONFIG_TMPFS_XATTR=y`, `CONFIG_TMPFS_POSIX_ACL=y`, `CONFIG_KALLSYMS=y`, `CONFIG_KALLSYMS_ALL=y`, `CONFIG_SECURITY_DMESG_RESTRICT=y`, `CONFIG_DEFAULT_BBR=y`, `CONFIG_DEFAULT_TCP_CONG="bbr"`.
- `config/ksun_only.fragment` *(`ksun-only` — most stable)*: `CONFIG_KSU=y`, `# CONFIG_KSU_DEBUG is not set`, `# CONFIG_KSU_SUSFS is not set`, and all four unused `CONFIG_KSU_SAMSUNG_*` options disabled.
- `config/ksun_susfs.fragment` *(`ksun-susfs` recommended daily driver, and opt-in `ksun-susfs-nomount`)*: `CONFIG_KSU=y`, `# CONFIG_KSU_DEBUG is not set`, `CONFIG_KSU_SUSFS=y` with all core SUSFS features enabled, `# CONFIG_KSU_SUSFS_ENABLE_LOG is not set`, `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y`, and `CONFIG_KSU_SAMSUNG_*` disabled.
- `config/nomount.fragment` *(opt-in `ksun-susfs-nomount` only)*: `CONFIG_NOMOUNT=y`.

## Zero-Drift KMI / ABI Contract

Every vendor `.ko` module verifies the `MODVERSIONS` CRC of every kernel symbol it imports against the running `6.6.56` kernel.

1. **Zero Struct Changes:** Neither KernelSU-Next, SUSFS, optional NoMount, `avoid_extra_s2idle_wake_attempts.patch`, `seq_lseek_null_guard.patch`, 6.6 CVE backports, nor `patches/harden_kernel.py` modify any exported GKI struct layout. `CONFIG_FANOTIFY` remains disabled per stock GKI 6.6 defconfig.
2. **Strict Post-Build ABI Gate (`scripts/abi_gate.sh`):**
   - Resolves `6.6.56`'s canonical in-tree `common/android/abi_gki_aarch64.stg`.
   - Enforces a `>= 5000` symbol floor on both `.stg` and `Module.symvers` so an empty parse can never pass silently.
   - Detects any duplicate symbol definitions with conflicting CRCs.
   - Hard-fails (`exit 1`) on **any** missing stock KMI symbol (`missing > 0`), **any** CRC mismatch (`drifted > 0`), or **any** Kleaf `kmi_symbol_list_violations_checked` violation.
   - Emits both `build-reports/abi-gate.txt` and `build-reports/abi-gate.json`.
3. **CI Release Gate:** The GitHub Actions `release` job re-verifies every built `abi-gate.txt` (`Status : PASSED`, `Missing symbols: 0`, `CRC mismatches : 0`) before publishing any release.
