# Flashing & Recovery Guide — Nubia RedMagic 10 Pro / 10S Pro (`NX789J` / `NX789S`)

> **Important:** Always back up your stock `boot_a` and `boot_b` partitions to a PC **before** flashing any kernel. Verify your stock kernel sublevel is **`6.6.56`** before flashing these builds.

---

## 1. Mandatory Version Matching (`uname -r`)

Run `adb shell uname -r` on stock firmware **before flashing**:

| Your Stock `adb shell uname -r` | Stock Firmware | Required Action |
|---|---|---|
| `6.6.56-android15-8-g38447e018c92-...-4k` | RedMagicOS 10 (Android 15) | **EXACT MATCH — Flash `6.6.56` (`2024-11`) builds from this repo** |
| Any other `6.6.x` (e.g. `6.6.92-*` on RedMagicOS 11) | Different vendor module baseline | **STOP — Do NOT flash mismatched sublevels.** Flashing `6.6.92` over `6.6.56` vendor modules (or vice versa) causes screen-off/suspend restarts even when KMI CRCs pass. |

### Choosing a `6.6.56` Variant

| Variant | AnyKernel3 ZIP Filename | Best For |
|---|---|---|
| **`ksun-susfs`** *(recommended daily driver)* | `AK3_NX789J_Android15_6.6.56_KSUN_SUSFS.zip` | KernelSU-Next + Phase 2 suspend-hardened SUSFS `v2.4.0` (no NoMount) |
| **`ksun-only`** *(most stable)* | `AK3_NX789J_Android15_6.6.56_KSUN_ONLY.zip` | Pure KernelSU-Next (`# CONFIG_KSU_SUSFS is not set`) — zero SUSFS VFS hooks, zero NoMount |
| `vanilla` | `AK3_NX789J_Android15_6.6.56_Vanilla.zip` | Pure AOSP `6.6.56` control build for isolating hardware/firmware issues |
| `ksun-susfs-nomount` *(optional / experimental)* | `AK3_NX789J_Android15_6.6.56_KSUN_SUSFS_NOMOUNT.zip` | Opt-in only if you explicitly need `00_NoMount-Module` |

---

## 2. Pre-Flight Checks & Mandatory Stock Backup

1. Confirm device identity, active slot, and running kernel:
   ```bash
   adb shell getprop ro.product.model
   adb shell getprop ro.boot.slot_suffix
   adb shell uname -r
   ```
   Confirm `uname -r` begins with `6.6.56-android15-8-`.
2. Confirm your bootloader is unlocked (`fastboot getvar unlocked` -> `yes`).
3. **Back up BOTH stock boot slots (`boot_a` and `boot_b`) to your PC:**
   - With existing root or recovery shell access:
     ```bash
     adb shell "su -c 'dd if=/dev/block/by-name/boot_a of=/sdcard/Download/stock_boot_a.img bs=4096'"
     adb shell "su -c 'dd if=/dev/block/by-name/boot_b of=/sdcard/Download/stock_boot_b.img bs=4096'"
     adb pull /sdcard/Download/stock_boot_a.img .
     adb pull /sdcard/Download/stock_boot_b.img .
     ```
   - Without root: extract `boot.img` from your exact matching Nubia `6.6.56` full firmware `payload.bin` using `payload-dumper-go`.
4. Verify downloaded checksums:
   ```bash
   sha256sum -c SHA256SUMS.txt
   ```

---

## 3. Critical NX789J-Specific Safety Rules

- **Do NOT touch `init_boot`, `vendor_boot`, or `dtbo`.** This kernel replaces **only** the core GKI `Image` inside `boot`.
- **NEVER run `fastboot flash vbmeta --disable-verity --disable-verification` on NX789J.** Disabling `vbmeta` verification causes a documented bootloader loop on RedMagic 10 Pro. `anykernel.sh` enforces `PATCH_VBMETA_FLAG=0`.

---

## 4. Method 1: Non-Destructive First Boot Test (`fastboot boot`, Recommended First Step)

Before flashing persistently, test-boot `boot.img` temporarily (reverts automatically on reboot):

```bash
adb reboot bootloader
fastboot devices
fastboot getvar current-slot

# Test recommended daily driver (or substitute KSUN_ONLY.img)
fastboot boot boot_NX789J_Android15_6.6.56_KSUN_SUSFS.img
```

Once booted:
1. Verify `adb shell uname -r` reports `6.6.56-android15-8-...`.
2. Unplug USB, turn **screen off**, and leave the phone idle for **5–10 minutes** to exercise full display power-down + `s2idle` deep sleep.
3. Wake with the power button and verify zero reboot (`adb shell uptime`).
4. Check Wi-Fi, cellular, audio, fingerprint, GPU, fan, and KernelSU-Next Manager `v3.4.2`.

---

## 5. Method 2: Persistent Flash via AnyKernel3 ZIP (Recommended)

1. Flash `AK3_NX789J_Android15_6.6.56_KSUN_SUSFS.zip` (or `AK3_NX789J_Android15_6.6.56_KSUN_ONLY.zip`) via custom recovery (TWRP / OrangeFox) or Kernel Flasher / Horizon Kernel Flasher.
2. `anykernel.sh` automatically:
   - Enforces `6.6.*`, warns loudly if the current kernel is not `6.6.56-*`, detects the active A/B slot (`IS_SLOT_DEVICE=auto`), and enforces `PATCH_VBMETA_FLAG=0`.
   - Verifies free space (`>= 100 MiB`), backs up your active `boot` partition, validates the backup (`>= 16 MiB`), and replaces only `Image`.
3. Reboot to Android and open **KernelSU-Next Manager `v3.4.2`** (matching default UAPI `v5`).

Alternatively, flash `boot.img` persistently via Fastboot:
```bash
# Replace boot_a with boot_b if 'fastboot getvar current-slot' returned 'b'
fastboot flash boot_a boot_NX789J_Android15_6.6.56_KSUN_SUSFS.img
fastboot reboot
```

---

## 6. Recovery from Bootloop or Unexpected Reboot

1. Force reboot into Fastboot / Bootloader mode by holding **Power + Volume Down** (or holding **Volume Down** while plugging in USB).
2. Restore your stock `6.6.56` `boot` backup to the active slot:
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
4. **If `ksun-susfs` ever exhibits an issue on your specific ROM build:** Switch immediately to `AK3_NX789J_Android15_6.6.56_KSUN_ONLY.zip` (zero SUSFS VFS hooks) or `Vanilla` to isolate whether a SUSFS userspace module or kernel hook was involved.
5. **Post-Recovery pstore Diagnostic Capture:** After booting back into stock or recovery, pull the kernel panic / watchdog log before reporting an issue:
   ```bash
   adb shell "su -c 'ls -la /sys/fs/pstore/'"
   adb shell "su -c 'cat /sys/fs/pstore/console-ramoops-0'" > console-ramoops-0.txt
   adb shell "su -c 'cat /sys/fs/pstore/dmesg-ramoops-0'" > dmesg-ramoops-0.txt 2>/dev/null || true
   ```
