### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers
## Adapted for Nubia RedMagic 10 Pro / 10S Pro (NX789J / NX789S / SM8750 / sun / aston) — Android 15/16 GKI 6.6

### AnyKernel setup
# global properties
properties() { '
kernel.string=NX789J Android 15 GKI 6.6.56 (KSUN + Hardened SUSFS)
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=NX789J
device.name2=NX789S
device.name3=sun
device.name4=aston
device.name5=REDMAGIC 10 Pro
device.name6=nx789j
# Compatibility is enforced strictly below via /proc/version (GKI 6.6.x) because
# /system/build.prop is often unmounted inside custom recoveries on dynamic-partition devices.
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
} # end attributes

## Android 15/16 GKI 2.0 partition layout on NX789J (SM8750):
##   boot_a/b        -> Header v4, 96 MiB, uncompressed ARM64 Image (no ramdisk) [TARGET]
##   init_boot_a/b   -> Generic Android ramdisk (8 MiB) [UNTOUCHED]
##   vendor_boot_a/b -> DTB + vendor ramdisk + early modules (96 MiB) [UNTOUCHED]
##   dtbo_a/b        -> Device tree overlays (18 MiB) [UNTOUCHED]
BLOCK=boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
# CRITICAL on NX789J: never patch vbmeta flags even if a prior Magisk install left
# PATCHVBMETAFLAG=true (disabling vbmeta verification triggers a documented bootloader loop).
PATCH_VBMETA_FLAG=0;
NO_MAGISK_CHECK=1;

# import functions/variables and setup patching (DO NOT REMOVE)
. tools/ak3-core.sh;

running_kver="$(cat /proc/version | awk '{print $3}')"
kver_short="$(printf '%s' "$running_kver" | awk -F'-' '{print $1}')"
dev_model="$(getprop ro.product.model 2>/dev/null || true)"
dev_name="$(getprop ro.product.device 2>/dev/null || true)"
dev_platform="$(getprop ro.board.platform 2>/dev/null || true)"
active_slot="${SLOT:-$(getprop ro.boot.slot_suffix 2>/dev/null || true)}"
[ "$active_slot" = "_a" ] && other_slot="_b" || other_slot="_a"

ui_print " "
ui_print "  Device   : ${dev_model:-unknown} (${dev_name:-unknown} / ${dev_platform:-unknown})"
ui_print "  Slot     : ${active_slot:-auto}"
ui_print "  Block    : ${BLOCK:-boot}"
ui_print "  Running  : ${running_kver:-unknown}"

if [ -f "$AKHOME/build_info.txt" ]; then
  while IFS= read -r line; do
    ui_print "  $line"
  done < "$AKHOME/build_info.txt"
fi

# Strictly enforce GKI 6.6 compatibility
case "$kver_short" in
  6.6.*)
    ui_print "  GKI 6.6  : OK ($kver_short)"
    ;;
  *)
    abort "  ERROR: Running kernel ($kver_short) is not GKI 6.6.x! Aborting to prevent bootloop."
    ;;
esac

# Check KMI generation parity (android15-8)
running_kmi="$(printf '%s' "$running_kver" | sed -n 's/.*-\(android15-[0-9][0-9]*\).*/\1/p')"
target_banner="$(grep -ao 'Linux version 6\.6\.[0-9]*-android15-[0-9]*' "$AKHOME/Image" 2>/dev/null | head -n1 || true)"
target_kver="$(printf '%s' "$target_banner" | awk '{print $3}' | awk -F'-' '{print $1}')"
target_kmi="$(printf '%s' "$target_banner" | sed -n 's/.*-\(android15-[0-9][0-9]*\).*/\1/p')"
if [ -n "$target_kver" ] && [ "$kver_short" != "$target_kver" ]; then
  ui_print "  NOTICE   : Running sublevel ($kver_short) -> Target sublevel ($target_kver)"
  ui_print "             On stock RedMagicOS 10 (6.6.56 vendor_dlkm), flashing 6.6.56 fixes"
  ui_print "             screen-off/suspend reboots caused by mismatched 6.6.92+ kernels."
fi
if [ -n "$running_kmi" ] && [ -n "$target_kmi" ] && [ "$running_kmi" != "$target_kmi" ]; then
  ui_print "  WARNING  : Running KMI ($running_kmi) != Image KMI ($target_kmi)!"
  ui_print "             Stock vendor .ko modules require matching KMI generation."
fi

# Verify target device identity
case "${dev_name}:${dev_platform}:${dev_model}" in
  *NX789J*|*NX789S*|*nx789j*|*nx789s*|*sun*|*aston*|*10\ Pro*|*10S\ Pro*)
    ui_print "  Target   : RedMagic 10 Pro / 10S Pro (NX789J / SM8750) verified"
    ;;
  *)
    ui_print "  WARNING  : Non-NX789J prop detected; proceeding only because GKI 6.6.x matched."
    ;;
esac

# Automatic backup of original active boot partition before writing (with free-space & size verification)
saved_backup=""
if [ -n "$BLOCK" ] && [ -e "$BLOCK" ]; then
  ts="$(date +%Y%m%d_%H%M%S)"
  for candidate in /sdcard/Download /data/media/0/Download /tmp; do
    [ -d "$candidate" ] && [ -w "$candidate" ] || continue
    avail_kb="$(df -k "$candidate" 2>/dev/null | awk 'NR==2 {print $4}' | tr -dc '0-9' || true)"
    if [ -n "$avail_kb" ] && [ "$avail_kb" -lt 102400 ]; then
      ui_print "  Backup   : Skipping $candidate (only ${avail_kb} KiB free; need >= 100 MiB)"
      continue
    fi
    backup_file="${candidate}/NX789J_backup_boot${active_slot}_${ts}.img"
    ui_print "  Backup   : Saving stock boot partition to $backup_file"
    if dd if="$BLOCK" of="$backup_file" bs=4096 2>/dev/null; then
      bsize="$(wc -c < "$backup_file" 2>/dev/null | tr -dc '0-9' || echo 0)"
      if [ "${bsize:-0}" -ge 16777216 ]; then
        saved_backup="$backup_file"
        ui_print "  Backup   : OK (${bsize} bytes)"
        break
      fi
      ui_print "  WARNING  : Backup at $backup_file looks truncated (${bsize} bytes); removing and trying fallback"
      rm -f "$backup_file"
    else
      ui_print "  WARNING  : Failed to write backup to $backup_file; cleaning up and trying fallback"
      rm -f "$backup_file"
    fi
  done
  if [ -z "$saved_backup" ]; then
    ui_print "  WARNING  : Automatic on-device backup could not be saved — ensure you have a PC backup!"
  fi
fi

# Unpack existing boot image, replace Image, preserve ramdisk if present (pure GKI v4 uses flash_boot)
split_boot;

if [ -f "$SPLITIMG/ramdisk.cpio" ]; then
  ui_print "  Mode     : Boot image with ramdisk -> unpack_ramdisk + write_boot"
  unpack_ramdisk;
  write_boot;
else
  ui_print "  Mode     : Pure GKI v4 boot (ramdisk in init_boot) -> flash_boot"
  flash_boot;
fi

ui_print " "
ui_print "  Done! Reboot system and open KernelSU-Next Manager."
ui_print "  Recovery :"
if [ -n "$saved_backup" ]; then
  ui_print "    Backup saved at : $saved_backup"
  ui_print "    Pull to PC      : adb pull $saved_backup stock_boot${active_slot:-_a}.img"
  ui_print "    Restore command : fastboot flash boot${active_slot:-_a} stock_boot${active_slot:-_a}.img"
else
  ui_print "    Restore command : fastboot flash boot${active_slot:-_a} <your_stock_boot.img>"
fi
ui_print "    Fallback slot   : fastboot --set-active=${other_slot#_}"
ui_print "    NEVER disable vbmeta verification on NX789J (bootloader loop risk)."
ui_print "  Repo     : https://github.com/Only7rb-coder/android_kernel_nubia_NX789J_KernelSU-Next_SUSFS"
ui_print " "
