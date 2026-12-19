# Flashing & Recovery Guide — Nubia RedMagic 10 Pro / 10S Pro (`NX789J` / `NX789S`)

> **Warning:** Builds in this repository are **Experimental** until verified on physical hardware. Flashing an untested kernel carries bootloop risk. Always back up your stock `boot_a` and `boot_b` partitions to a PC **before** flashing.

---

## 1. Version Matching Table (`uname -r` -> Correct Build)

Run `adb shell uname -r` on your device first and match your exact stock GKI baseline:

| Your Stock `adb shell uname -r` | Stock Firmware | Required Kernel Build | AnyKernel3 ZIP Filename |
|---|---|---|---|
| `6.6.92-android15-8-g3637f4904cf5-...-4k` | RedMagicOS 11 (Android 16) | **`2025-07` (`6.6.92`)** | `AK3_NX789J_Android15_6.6.92_KSUN_SUSFS_NOMOUNT.zip` or `*_KSUN_SUSFS.zip` |
| `6.6.56-android15-8-g38447e018c92-...-4k` | RedMagicOS 10 (Android 15) | **`2024-11` (`6.6.56`)** | `AK3_NX789J_Android15_6.6.56_KSUN_SUSFS_NOMOUNT.zip` or `*_KSUN_SUSFS.zip` |

**Choosing a Variant:**
- `KSUN_SUSFS_NOMOUNT`: Full stack with KernelSU-Next + SUSFS `v2.4.0` + NoMount Prism VFS (`v1.36.14`) + `_hook` / `_pathhide` / `_ghost`. Pair with `00_NoMount-Module` from [`Bouteillepleine/NoMount-Suite`](https://github.com/Bouteillepleine/NoMount-Suite/releases).
- `KSUN_SUSFS`: Standard KernelSU-Next + SUSFS `v2.4.0` without NoMount or `_pathhide`/`_ghost` cloaks.
- `Vanilla`: Pure AOSP GKI 6.6 control image (no root / no SUSFS / no NoMount).

---

## 2. Pre-Flight Checks & Mandatory Stock Backup

1. Confirm device identity, active slot, and running kernel:
   ```bash
   adb shell getprop ro.product.model
   adb shell getprop ro.boot.slot_suffix
   adb shell uname -r
   ```
2. Confirm your bootloader is unlocked (`fastboot getvar unlocked` -> `yes`).
3. **Back up BOTH stock boot slots (`boot_a` and `boot_b`) to your PC:**
   - If you already have root or custom recovery shell access:
     ```bash
     adb shell "su -c 'dd if=/dev/block/by-name/boot_a of=/sdcard/Download/stock_boot_a.img bs=4096'"
     adb shell "su -c 'dd if=/dev/block/by-name/boot_b of=/sdcard/Download/stock_boot_b.img bs=4096'"
     adb pull /sdcard/Download/stock_boot_a.img .
     adb pull /sdcard/Download/stock_boot_b.img .
     ```
   - Otherwise, extract `boot.img` from your exact matching Nubia full firmware `payload.bin` using `payload-dumper-go` before flashing.
4. Verify downloaded release checksums:
   ```bash
   sha256sum -c SHA256SUMS.txt
   ```

---

## 3. Critical NX789J-Specific Safety Rules

- **Do NOT touch `init_boot`, `vendor_boot`, or `dtbo`.** This kernel replaces **only** the core GKI `Image` inside `boot`.
- **NEVER run `fastboot flash vbmeta --disable-verity --disable-verification` on NX789J.** Disabling `vbmeta` verification is documented to cause a bootloader loop on RedMagic 10 Pro (`NX789J`). Our AnyKernel3 installer explicitly sets `PATCH_VBMETA_FLAG=0` so even a prior Magisk installation cannot trigger vbmeta flag patching.

---

## 4. Method 1: AnyKernel3 Flashable ZIP (Recommended)

1. Flash `AK3_NX789J_Android15_<ver>_<VARIANT>.zip` via custom recovery (TWRP / OrangeFox) or a kernel flasher app (Kernel Flasher / Horizon Kernel Flasher).
2. `anykernel.sh` automatically:
   - Enforces `6.6.*` kernel compatibility (aborts otherwise) and warns if KMI generation (`android15-8`) differs.
   - Detects the active A/B slot automatically (`IS_SLOT_DEVICE=auto`) and forces `PATCH_VBMETA_FLAG=0`.
   - Checks free space (`>= 100 MiB`), backs up your active stock `boot` partition to `/sdcard/Download/` (or `/data/media/0/Download` / `/tmp`), and validates the backup is `>= 16 MiB` before modifying `boot`.
   - Replaces only `Image` inside `boot` while preserving your existing AVB header layout.
3. Reboot to Android, install **KernelSU-Next Manager `v3.4.2`** (matching default UAPI `v5`), and verify root + vendor subsystems.

---

## 5. Method 2: Fastboot `boot.img` (Advanced / First-Boot Testing)

When testing an Experimental build for the first time, **test-boot without flashing** first if supported by your bootloader:

```bash
# Enter bootloader
adb reboot bootloader

# Verify device & active slot
fastboot devices
fastboot getvar current-slot

# Non-destructive temporary boot test (reverts automatically on next reboot)
fastboot boot boot_NX789J_Android15_6.6.92_KSUN_SUSFS_NOMOUNT.img
```

Only after confirming clean boot, Wi-Fi, cellular, audio, GPU, and KernelSU-Next Manager connectivity, flash persistently to your active slot:

```bash
# Replace boot_a with boot_b if 'fastboot getvar current-slot' returned 'b'
fastboot flash boot_a boot_NX789J_Android15_6.6.92_KSUN_SUSFS_NOMOUNT.img
fastboot reboot
```

---

## 6. Recovery from Bootloop

1. Force reboot into Fastboot / Bootloader mode by holding **Power + Volume Down** (or **Volume Down** while plugging in USB).
2. Check active slot and restore your stock `boot` backup:
   ```bash
   fastboot getvar current-slot
   # If current-slot is a:
   fastboot flash boot_a stock_boot_a.img
   # If current-slot is b:
   fastboot flash boot_b stock_boot_b.img
   fastboot reboot
   ```
3. **Alternate Slot Fallback (if you do not have your PC backup handy and the inactive slot still holds intact stock firmware):**
   ```bash
   fastboot --set-active=other
   fastboot reboot
   ```
4. **Post-Recovery Diagnostics:** If a boot failure occurred, capture `/sys/fs/pstore/console-ramoops-0` after booting back into stock/recovery (`adb shell cat /sys/fs/pstore/console-ramoops-0`) to identify the exact fault before reporting an issue.
