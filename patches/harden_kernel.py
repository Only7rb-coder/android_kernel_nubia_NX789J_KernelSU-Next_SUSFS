#!/usr/bin/env python3
"""Memory-safety and concurrency fixes for NX789J android15-6.6 (KernelSU-Next + SUSFS).

1. SUSFS (fs/susfs.c):
   - Fixes fsnotify_mark slab memory leak in susfs_sdcard_monitor_fn by providing
     .free_mark = susfs_free_mark, calling fsnotify_destroy_mark()/fsnotify_put_mark()
     + fsnotify_wait_marks_destroyed() before fsnotify_destroy_group(), and cleaning
     up the group cleanly if watch_one_dir() fails.
2. KernelSU-Next (kernel/supercall/supercall.c):
   - Fixes race condition in ksu_handle_toolkit_reboot() where toolkit_orig_release
     and toolkit_orig_version were read/written outside uts_sem.
   - Guards ksu_close_fd(fd) in ksu_install_fd_tw_func() against negative errnos.

Idempotent and anchor-checked; fails loudly if upstream source drifts unexpectedly.
"""

import os
import sys


def patch_susfs_fsnotify_leak(common_dir: str) -> None:
    susfs_c = os.path.join(common_dir, "fs", "susfs.c")
    if not os.path.isfile(susfs_c):
        print(f"[!] {susfs_c} not found; skipping SUSFS fsnotify lifetime fix")
        return

    src = open(susfs_c, "r", encoding="utf-8").read()
    if "NX789J_AUDIT_SUSFS_FSNOTIFY_FIXED" in src:
        print("[*] SUSFS fsnotify lifetime fix already applied")
        return

    old_cleanup = """\tgrp = xchg(&g, NULL);
\tif (grp)
\t\tfsnotify_destroy_group(grp);"""

    new_cleanup = """\t/* NX789J_AUDIT_SUSFS_FSNOTIFY_FIXED */
\t{
\t\tstruct fsnotify_mark *mark = xchg(&g_watch.mark, NULL);
\t\tgrp = xchg(&g, NULL);
\t\tif (grp) {
\t\t\tif (mark) {
\t\t\t\tfsnotify_destroy_mark(mark, grp);
\t\t\t\tfsnotify_put_mark(mark);
\t\t\t}
\t\t\tfsnotify_wait_marks_destroyed();
\t\t\tfsnotify_destroy_group(grp);
\t\t}
\t}"""

    if old_cleanup not in src:
        raise SystemExit("ERROR: Expected susfs_sdcard_cleanup_fn() block not found in fs/susfs.c")
    src = src.replace(old_cleanup, new_cleanup, 1)

    old_ops = """static const struct fsnotify_ops fsnotify_ops = {
\t.handle_inode_event = susfs_handle_sdcard_inode_event,
};"""

    new_ops = """static void susfs_free_mark(struct fsnotify_mark *mark)
{
\tkfree(mark);
}

static const struct fsnotify_ops fsnotify_ops = {
\t.handle_inode_event = susfs_handle_sdcard_inode_event,
\t.free_mark = susfs_free_mark,
};"""

    if old_ops not in src:
        raise SystemExit("ERROR: Expected fsnotify_ops definition not found in fs/susfs.c")
    src = src.replace(old_ops, new_ops, 1)

    old_mon = """\tif (IS_ERR(g)) {
\t\treturn PTR_ERR(g);
\t}

\tret = watch_one_dir(&g_watch);

\tSUSFS_LOGI("ret: %d\\n", ret);

\treturn 0;"""

    new_mon = """\tif (IS_ERR(g)) {
\t\tint err = PTR_ERR(g);
\t\tg = NULL;
\t\treturn err;
\t}

\tret = watch_one_dir(&g_watch);
\tif (ret) {
\t\tstruct fsnotify_group *grp = xchg(&g, NULL);
\t\tif (grp)
\t\t\tfsnotify_destroy_group(grp);
\t\tif (static_key_enabled(&susfs_is_sdcard_android_data_not_decrypted))
\t\t\tstatic_branch_disable(&susfs_is_sdcard_android_data_not_decrypted);
\t}

\tSUSFS_LOGI("ret: %d\\n", ret);

\treturn ret;"""

    if old_mon not in src:
        raise SystemExit("ERROR: Expected susfs_sdcard_monitor_fn() tail not found in fs/susfs.c")
    src = src.replace(old_mon, new_mon, 1)

    with open(susfs_c, "w", encoding="utf-8") as fh:
        fh.write(src)
    print("[+] Fixed fsnotify_mark/group lifetime and error cleanup in fs/susfs.c")


def patch_ksun_supercall(ksun_dir: str) -> None:
    sc_c = os.path.join(ksun_dir, "kernel", "supercall", "supercall.c")
    if not os.path.isfile(sc_c):
        print(f"[!] {sc_c} not found; skipping KernelSU-Next supercall fix")
        return

    src = open(sc_c, "r", encoding="utf-8").read()
    if "NX789J_AUDIT_SUPERCALL_FIXED" in src:
        print("[*] KernelSU-Next supercall.c fixes already applied")
        return

    old_tw = """    if (copy_to_user(tw->outp, &fd, sizeof(fd))) {
        pr_err("install ksu fd reply err\\n");
        ksu_close_fd(fd);
    }"""
    new_tw = """    /* NX789J_AUDIT_SUPERCALL_FIXED */
    if (copy_to_user(tw->outp, &fd, sizeof(fd))) {
        pr_err("install ksu fd reply err\\n");
        if (fd >= 0)
            ksu_close_fd(fd);
    }"""
    if old_tw not in src:
        raise SystemExit("ERROR: Expected ksu_install_fd_tw_func() block not found in supercall.c")
    src = src.replace(old_tw, new_tw, 1)

    old_uts = """        if (toolkit_orig_release[0] == '\\0') {
            struct new_utsname *u_curr = utsname();
            // we save current version as the original before modifying
            strscpy(toolkit_orig_release, u_curr->release, sizeof(toolkit_orig_release));
            strscpy(toolkit_orig_version, u_curr->version, sizeof(toolkit_orig_version));
        }

        // so user can reset
        if (!strcmp(release_buf, "default") || !strcmp(version_buf, "default")) {
            memcpy(release_buf, toolkit_orig_release, sizeof(toolkit_orig_release));
            memcpy(version_buf, toolkit_orig_version, sizeof(toolkit_orig_version));
        }

        struct new_utsname *u = utsname();
        down_write(&uts_sem);
        strscpy(u->release, release_buf, sizeof(u->release));
        strscpy(u->version, version_buf, sizeof(u->version));
        up_write(&uts_sem);"""

    new_uts = """        struct new_utsname *u = utsname();
        down_write(&uts_sem);
        if (toolkit_orig_release[0] == '\\0') {
            strscpy(toolkit_orig_release, u->release, sizeof(toolkit_orig_release));
            strscpy(toolkit_orig_version, u->version, sizeof(toolkit_orig_version));
        }

        if (!strcmp(release_buf, "default") || !strcmp(version_buf, "default")) {
            memcpy(release_buf, toolkit_orig_release, sizeof(toolkit_orig_release));
            memcpy(version_buf, toolkit_orig_version, sizeof(toolkit_orig_version));
        }

        strscpy(u->release, release_buf, sizeof(u->release));
        strscpy(u->version, version_buf, sizeof(u->version));
        up_write(&uts_sem);"""

    if old_uts not in src:
        raise SystemExit("ERROR: Expected uts_sem block not found in supercall.c")
    src = src.replace(old_uts, new_uts, 1)

    with open(sc_c, "w", encoding="utf-8") as fh:
        fh.write(src)
    print("[+] Fixed uts_sem race and negative-fd guard in KernelSU-Next supercall.c")


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(f"Usage: {sys.argv[0]} <kernel_common_dir> <kernelsu_next_dir>")
    patch_susfs_fsnotify_leak(sys.argv[1])
    patch_ksun_supercall(sys.argv[2])


if __name__ == "__main__":
    main()
