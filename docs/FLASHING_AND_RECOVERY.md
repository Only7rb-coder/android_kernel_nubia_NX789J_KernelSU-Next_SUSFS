# Flashing & Recovery Guide — Nubia RedMagic 10 Pro (`NX789J`)

> **Warning:** Builds in this repository are **Experimental** until verified on physical hardware. Flashing an untested kernel carries bootloop risk. Always back up your stock `boot_a` and `boot_b` partitions to a PC first.

## Pre-Flight Checks

1. Verify your device model and current kernel version:
   ```bash
   adb shell getprop ro.product.model
   adb shell uname -r
   ```
   - `6.6.92-android15-8-...` -> use the **`2025-07`** build (RedMagicOS 11 / Android 16).
   - `6.6.56-android15-8-...` -> use the **`2024-11`** build (RedMagicOS 10 / Android 15).
2. Confirm your bootloader is unlocked.
3. Back up stock `boot_a` and `boot_b` (from rooted shell, recovery, or extracted from your matching firmware payload) and copy them to your PC.
4. Verify downloaded file integrity:
   ```bash
   sha256sum -c SHA256SUMS.txt
   ```

## Important NX789J-Specific Caution

- **Do NOT touch `init_boot`, `vendor_boot`, or `dtbo`.** This kernel replaces only the core GKI `Image` inside `boot`.
- **Do NOT run `fastboot flash vbmeta --disable-verity --disable-verification` on NX789J.** Community testing on RedMagic 10 Pro documents a bootloader loop when forcing those flags on `vbmeta`.

## Method 1: AnyKernel3 Flashable ZIP (Recommended)

1. Flash `AK3_NX789J_Android15_6.6.*_KSUN_SUSFS.zip` using custom recovery (TWRP / OrangeFox) or a kernel flasher app (Kernel Flasher / Horizon Kernel Flasher).
2. `anykernel.sh` will:
   - Verify the running kernel is `6.6.*` (aborts otherwise).
   - Detect the active A/B slot automatically (`is_slot_device=auto`).
   - Save an automatic backup of your active stock `boot` partition to `/sdcard/Download/` (or `/tmp/`) before writing.
   - Replace only the `Image` inside `boot` while keeping AVB/header structure intact.
3. Reboot to Android and open **KernelSU-Next Manager**.

## Method 2: Fastboot `boot.img` (Advanced)

Prefer `fastboot boot` first when testing an experimental image if supported by your bootloader, or flash directly to your active slot only when you have a verified stock `boot.img` ready:

```bash
fastboot getvar current-slot
fastboot flash boot_a boot_NX789J_Android15_6.6.92_KSUN_SUSFS.img   # match current-slot
fastboot reboot
```

## Recovery from Bootloop

1. Hold **Power + Volume Down** to enter Fastboot / Bootloader mode.
2. Check active slot and restore your stock backup:
   ```bash
   fastboot getvar current-slot
   fastboot flash boot_a stock_boot_a.img   # or boot_b if current-slot is b
   fastboot reboot
   ```
3. If needed, you can also switch to the alternate intact slot (`fastboot set_active other`) provided that slot contains a known-good stock boot image.
