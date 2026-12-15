#!/usr/bin/env python3
"""Extend SUSFS's compile-time kallsyms symbol filter to also strip NoMount,
_pathhide, _ghost, and _hook symbols when CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y.

Only affects the embedded /proc/kallsyms table (zero impact on KMI/ABI
Module.symvers exports). Idempotent.

Usage: hide_nomount_kallsyms.py <common_dir>
"""

import os
import sys

MARKER = "NX789J_NOMOUNT_KALLSYMS_HIDE"


def patch_kallsyms(common_dir: str) -> None:
    target = os.path.join(common_dir, "scripts", "kallsyms.c")
    if not os.path.isfile(target):
        raise SystemExit(f"ERROR: {target} not found")

    src = open(target, "r", encoding="utf-8").read()
    if MARKER in src:
        print(f"[*] {target} already has NoMount/cloak kallsyms filter")
        return

    anchor = """\tif (ksu_susfs_symbol_hide)
\t\tfor (p = ksu_susfs_prefixes; *p; p++)
\t\t\tif (!strcmp(name, *p))
\t\t\t\treturn true;"""

    replacement = """\tif (ksu_susfs_symbol_hide) {
\t\t/* NX789J_NOMOUNT_KALLSYMS_HIDE */
\t\tstatic const char * const nm_hide_prefixes[] = {
\t\t\t"nomount", "__kcfi_typeid_nomount",
\t\t\t"__initcall__kmod_nomount", "__initcall_nomount",
\t\t\t"nm_uid_", "nm_inode_hidden", "nm_open_gate",
\t\t\t"nm_fionread_", "nm_fioqsize_", "nm_lock_eof",
\t\t\t"nm_raw_eof", "nm_raw_bytes", "nm_vfs_", "nm_rule",
\t\t\t"__kcfi_typeid_nm_",
\t\t\t"vfs_map_meta_override", "__kcfi_typeid_vfs_map_meta_override",
\t\t\t"pathhide", "__kcfi_typeid_pathhide",
\t\t\t"ph_show_smap", "__kcfi_typeid_ph_show_smap",
\t\t\t"ghost_", "__kcfi_typeid_ghost_",
\t\t\t"sel_poison_ctx", "sel_hidden_bytes",
\t\t\tNULL
\t\t};
\t\tfor (p = ksu_susfs_prefixes; *p; p++)
\t\t\tif (!strcmp(name, *p))
\t\t\t\treturn true;
\t\tfor (p = nm_hide_prefixes; *p; p++)
\t\t\tif (!strncmp(name, *p, strlen(*p)))
\t\t\t\treturn true;
\t}"""

    if anchor not in src:
        raise SystemExit(
            f"ERROR: Expected ksu_susfs_symbol_hide loop not found in {target}"
        )

    src = src.replace(anchor, replacement, 1)
    with open(target, "w", encoding="utf-8") as fh:
        fh.write(src)
    print(f"[+] Extended kallsyms symbol hiding for NoMount/pathhide/ghost/_hook in {target}")


def main() -> int:
    if len(sys.argv) != 2:
        sys.exit("usage: hide_nomount_kallsyms.py <common_dir>")
    patch_kallsyms(sys.argv[1])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
