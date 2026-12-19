#!/usr/bin/env python3
"""Generate an AOSP Android Boot Image Header v4 (pure GKI, no ramdisk) for NX789J.

On Nubia RedMagic 10 Pro (NX789J / SM8750 / sun / aston), Android 15/16 GKI 2.0 splits:
  - boot_a / boot_b        : Header v4, 96 MiB, uncompressed ARM64 Image, ramdisk_size=0
  - init_boot_a / b        : Generic Android ramdisk (8 MiB, untouched)
  - vendor_boot_a / b      : DTB + vendor ramdisk + cmdline + bootconfig (96 MiB, untouched)
  - dtbo_a / b             : Device Tree Overlays (18 MiB, untouched)

Per AOSP GKI v4 specification, os_version in boot_img_hdr_v4 defaults to 0 while OS version
and security patch level are stored in the AVB hash footer properties.

Usage: mkbootimg_v4.py <Image> <output_boot.img> [--os-version ""] [--os-patch-level ""]
"""

import argparse
import re
import struct
from pathlib import Path

BOOT_MAGIC = b"ANDROID!"
HEADER_VERSION = 4
HEADER_SIZE = 1584
PAGE_SIZE = 4096
DEFAULT_MAX_BOOT_SIZE = 100663296  # 96 MiB NX789J boot_a/b partition size
AVB_FOOTER_RESERVE = 65536         # 64 KiB headroom for AVB hash footer


def encode_os_version(os_version: str, os_patch_level: str) -> int:
    ver_val = 0
    if os_version:
        parts = [int(p) for p in os_version.split(".")]
        while len(parts) < 3:
            parts.append(0)
        a, b, c = parts[:3]
        ver_val = ((a & 0x7F) << 14) | ((b & 0x7F) << 7) | (c & 0x7F)

    patch_val = 0
    m = re.match(r"^(\d{4})-(\d{2})$", os_patch_level or "")
    if m:
        year = max(2000, int(m.group(1))) - 2000
        month = int(m.group(2))
        patch_val = ((year & 0x7F) << 4) | (month & 0x0F)

    return (ver_val << 11) | patch_val


def align_page(size: int) -> int:
    rem = size % PAGE_SIZE
    return 0 if rem == 0 else PAGE_SIZE - rem


def pack_boot_v4(
    kernel_path: Path,
    output_path: Path,
    os_version: str,
    os_patch_level: str,
    max_size: int = DEFAULT_MAX_BOOT_SIZE,
) -> None:
    kernel = kernel_path.read_bytes()
    if len(kernel) < 64 or kernel[56:60] != b"ARMd":
        raise ValueError(f"{kernel_path} does not have a valid ARM64 Linux Image magic (ARMd)")

    pad = align_page(len(kernel))
    total_raw_size = PAGE_SIZE + len(kernel) + pad
    if max_size > 0 and total_raw_size + AVB_FOOTER_RESERVE > max_size:
        raise ValueError(
            f"Packed boot image ({total_raw_size} bytes + {AVB_FOOTER_RESERVE} AVB reserve) "
            f"exceeds partition size limit ({max_size} bytes)!"
        )

    os_ver_word = encode_os_version(os_version, os_patch_level)
    cmdline = b"\x00" * 1536

    header = struct.pack(
        "<8s9I1536sI",
        BOOT_MAGIC,
        len(kernel),     # kernel_size
        0,               # ramdisk_size (ramdisk lives in init_boot on GKI 2.0)
        os_ver_word,     # os_version (0 per AOSP GKI v4 standard unless explicitly set)
        HEADER_SIZE,     # header_size
        0, 0, 0, 0,      # reserved[4]
        HEADER_VERSION,  # header_version = 4
        cmdline,         # cmdline (empty; vendor_boot owns cmdline/bootconfig)
        0,               # signature_size
    )
    header += b"\x00" * (PAGE_SIZE - len(header))

    with output_path.open("wb") as fh:
        fh.write(header)
        fh.write(kernel)
        if pad:
            fh.write(b"\x00" * pad)

    print(
        f"[+] Packed NX789J GKI v4 boot image: {output_path} "
        f"({output_path.stat().st_size} bytes, kernel={len(kernel)} bytes, hdr_os_ver=0x{os_ver_word:08x})"
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="Pack pure GKI header v4 boot.img for NX789J")
    parser.add_argument("kernel", type=Path, help="Path to uncompressed ARM64 Image")
    parser.add_argument("output", type=Path, help="Output boot.img path")
    parser.add_argument("--os-version", default="", help="Header OS version (default: empty/0 per AOSP GKI v4)")
    parser.add_argument("--os-patch-level", default="", help="Header OS patch level YYYY-MM (default: empty/0)")
    parser.add_argument(
        "--max-size",
        type=int,
        default=DEFAULT_MAX_BOOT_SIZE,
        help=f"Maximum target boot partition size in bytes (default: {DEFAULT_MAX_BOOT_SIZE}, 0 disables check)",
    )
    args = parser.parse_args()

    pack_boot_v4(args.kernel, args.output, args.os_version, args.os_patch_level, args.max_size)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
