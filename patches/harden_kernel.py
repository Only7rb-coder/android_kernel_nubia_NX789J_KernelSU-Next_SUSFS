#!/usr/bin/env python3
"""Memory-safety, concurrency, security, and stealth fixes for NX789J android15-6.6.

Applies anchor-checked, idempotent kernel C fixes across:
1. fs/susfs.c:
   - Fixes fsnotify_mark/group slab leak & error cleanup in susfs_sdcard_monitor_fn()
     (version-aware for both susfs_fsnotify_group/susfs_watch_dir_data_media_0 and legacy g/g_watch).
   - Shrinks static hash tables (SUS_AVD_ALLOWED_HLIST 16->10, SUS_KSTAT_HLIST 14->10,
     OPEN_REDIRECT_HLIST 14->10) saving ~744 KiB static .bss RAM.
   - Caps SUS_AVD_ALLOWED_HLIST at 4096 entries and uses GFP_KERNEL under mutex.
   - Snapshots utsname() under down_read(&uts_sem) and fixes off-by-one strscpy length
     in susfs_set_uname().
   - Serializes lazy fake_cmdline_or_bootconfig allocation with a mutex + smp_store_release
     and pairs the reader with smp_load_acquire + NULL guard.
   - Zeroes wd->kpath after path_put() on error paths and disables the sdcard static key
     if susfs_sdcard_monitor_fn() exits early.
2. drivers/kernelsu/supercall/supercall.c:
   - Fixes uts_sem race in ksu_handle_toolkit_reboot() and guards negative fd in ksu_close_fd().
3. drivers/kernelsu/policy/app_profile.c:
   - Fixes CAP_DAC_READ_SEARCH bitmask bug (BIT_ULL(CAP_DAC_READ_SEARCH) instead of raw index 2).
   - Fixes dropped error code on set_cred_ucounts() failure.
4. security/selinux/ss/services.c:
   - Refactors mask_dirty_sepolicy_edges into NULL-checked selinux_mask_dirty_edges()
     and invokes it from BOTH security_compute_av_user() and susfs_security_compute_av_user()
     (closing the SUSFS bypass for app UIDs >= 10000).
5. fs/pathhide.c:
   - Replaces global IRQ-disabling spin_lock_irqsave(&ph_lock) on the VFS/procfs reader
     hot path with RCU-published immutable rule snapshots (zero IRQ disable, zero contention).
6. fs/proc/ghost.c:
   - Replaces mutable lockless UID/CUID arrays with RCU-published immutable snapshots,
     eliminating swap-with-last reader races and fail-open replace windows.
   - Adds fast-path early return in ghost_hidden_path() when ghost_nrules == 0 before d_path().
7. fs/nomount.h & net/netlink/af_netlink.c:
   - Silences release-build NoMount printk tags (nm_warn/nm_err) when NOMOUNT_DEBUG is unset.
   - Hides NOMOUNT_NL_PROTO (29) from /proc/net/netlink for non-root callers.
"""

import os
import re
import sys


def patch_susfs(common_dir: str) -> None:
    susfs_c = os.path.join(common_dir, "fs", "susfs.c")
    if not os.path.isfile(susfs_c):
        print(f"[!] {susfs_c} not found; skipping SUSFS hardening")
        return

    src = open(susfs_c, "r", encoding="utf-8").read()

    # 1a. fsnotify_mark/group lifetime & cleanup
    if "NX789J_AUDIT_SUSFS_FSNOTIFY_FIXED" not in src:
        # Upstream SUSFS >= 5391c3b renamed g -> susfs_fsnotify_group and
        # g_watch -> susfs_watch_dir_data_media_0; support both cleanly.
        if "xchg(&susfs_fsnotify_group, NULL)" in src:
            grp_var = "susfs_fsnotify_group"
            watch_var = "susfs_watch_dir_data_media_0"
        elif "xchg(&g, NULL)" in src:
            grp_var = "g"
            watch_var = "g_watch"
        else:
            raise SystemExit("ERROR: Expected susfs_sdcard_cleanup_fn() block not found in fs/susfs.c")

        old_cleanup = f"""\tgrp = xchg(&{grp_var}, NULL);
\tif (grp)
\t\tfsnotify_destroy_group(grp);"""

        new_cleanup = f"""\t/* NX789J_AUDIT_SUSFS_FSNOTIFY_FIXED */
\t{{
\t\tstruct fsnotify_mark *mark = xchg(&{watch_var}.mark, NULL);
\t\tgrp = xchg(&{grp_var}, NULL);
\t\tif (grp) {{
\t\t\tif (mark) {{
\t\t\t\tfsnotify_destroy_mark(mark, grp);
\t\t\t\tfsnotify_put_mark(mark);
\t\t\t}}
\t\t\tfsnotify_wait_marks_destroyed();
\t\t\tfsnotify_destroy_group(grp);
\t\t}}
\t}}"""

        if old_cleanup not in src:
            raise SystemExit(f"ERROR: Expected susfs_sdcard_cleanup_fn() block ({grp_var}) not found in fs/susfs.c")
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

        old_mon = f"""\tif (IS_ERR({grp_var})) {{
\t\treturn PTR_ERR({grp_var});
\t}}

\tret = watch_one_dir(&{watch_var});

\tSUSFS_LOGI("ret: %d\\n", ret);

\treturn 0;"""

        new_mon = f"""\tif (IS_ERR({grp_var})) {{
\t\tint err = PTR_ERR({grp_var});
\t\t{grp_var} = NULL;
\t\tif (static_key_enabled(&susfs_is_sdcard_android_data_not_decrypted))
\t\t\tstatic_branch_disable(&susfs_is_sdcard_android_data_not_decrypted);
\t\treturn err;
\t}}

\tret = watch_one_dir(&{watch_var});
\tif (ret) {{
\t\tstruct fsnotify_group *grp = xchg(&{grp_var}, NULL);
\t\tif (grp)
\t\t\tfsnotify_destroy_group(grp);
\t\tif (static_key_enabled(&susfs_is_sdcard_android_data_not_decrypted))
\t\t\tstatic_branch_disable(&susfs_is_sdcard_android_data_not_decrypted);
\t}}

\tSUSFS_LOGI("ret: %d\\n", ret);

\treturn ret;"""

        if old_mon not in src:
            raise SystemExit(f"ERROR: Expected susfs_sdcard_monitor_fn() tail ({grp_var}) not found in fs/susfs.c")
        src = src.replace(old_mon, new_mon, 1)

    # 1b. Static .bss hash table sizing, AVD rule cap + GFP_KERNEL, uname uts_sem,
    #     bootconfig mutex, stale kpath zeroing, and domain-check static key reset
    if "NX789J_AUDIT_SUSFS_MEM_LOCK_FIXED" not in src:
        old_log_else = """#else
#define SUSFS_LOGI(fmt, ...) 
#define SUSFS_LOGE(fmt, ...) 
#endif"""
        new_log_else = """#else
#define SUSFS_LOGI(fmt, ...) do { } while (0)
#define SUSFS_LOGE(fmt, ...) do { } while (0)
#define SUSFS_LOGI_RL(fmt, ...) do { } while (0)
#define SUSFS_LOGE_RL(fmt, ...) do { } while (0)
#endif"""
        if old_log_else in src:
            src = src.replace(old_log_else, new_log_else, 1)
        elif "#define SUSFS_LOGI_RL" in src and "#define SUSFS_LOGI_RL(fmt, ...) do" not in src:
            src = re.sub(
                r"#else\n#define SUSFS_LOGI\(fmt, \.\.\.\)[ \t]*\n#define SUSFS_LOGE\(fmt, \.\.\.\)[ \t]*\n#endif",
                new_log_else,
                src,
                count=1,
            )

        if "#include <linux/utsname.h>" not in src:
            src = src.replace(
                "#include <linux/init_task.h>\n",
                "#include <linux/init_task.h>\n#include <linux/utsname.h>\n",
                1,
            )

        old_avd_ht = "static DEFINE_HASHTABLE(SUS_AVD_ALLOWED_HLIST, 16);"
        new_avd_ht = (
            "/* NX789J_AUDIT_SUSFS_MEM_LOCK_FIXED */\n"
            "static DEFINE_HASHTABLE(SUS_AVD_ALLOWED_HLIST, 10);\n"
            "static atomic_t susfs_avd_rule_count = ATOMIC_INIT(0);\n"
            "#define SUSFS_MAX_AVD_RULES 4096"
        )
        if old_avd_ht not in src:
            raise SystemExit("ERROR: SUS_AVD_ALLOWED_HLIST anchor not found in fs/susfs.c")
        src = src.replace(old_avd_ht, new_avd_ht, 1)

        src = src.replace(
            "static DEFINE_HASHTABLE(SUS_KSTAT_HLIST, 14);",
            "static DEFINE_HASHTABLE(SUS_KSTAT_HLIST, 10);",
            1,
        )
        src = src.replace(
            "static DEFINE_HASHTABLE(OPEN_REDIRECT_HLIST, 14);",
            "static DEFINE_HASHTABLE(OPEN_REDIRECT_HLIST, 10);",
            1,
        )

        old_avd_alloc = """\tentry = kzalloc(sizeof(*entry), GFP_ATOMIC);
\tif (!entry) {
\t\terr = -ENOMEM;
\t\tgoto unlock;
\t}

\tentry->s_type = s_type;
\tentry->t_type = t_type;
\tentry->c_type = c_type;
\tentry->orig_avd_allowed = orig_avd_allowed;

\thash_add_rcu(SUS_AVD_ALLOWED_HLIST, &entry->node, key);"""

        new_avd_alloc = """\tif (atomic_read(&susfs_avd_rule_count) >= SUSFS_MAX_AVD_RULES) {
\t\terr = -ENOSPC;
\t\tgoto unlock;
\t}

\tentry = kzalloc(sizeof(*entry), GFP_KERNEL);
\tif (!entry) {
\t\terr = -ENOMEM;
\t\tgoto unlock;
\t}

\tentry->s_type = s_type;
\tentry->t_type = t_type;
\tentry->c_type = c_type;
\tentry->orig_avd_allowed = orig_avd_allowed;

\thash_add_rcu(SUS_AVD_ALLOWED_HLIST, &entry->node, key);
\tatomic_inc(&susfs_avd_rule_count);"""

        if old_avd_alloc not in src:
            raise SystemExit("ERROR: susfs_add_sus_avd_allowed_by_type alloc anchor not found in fs/susfs.c")
        src = src.replace(old_avd_alloc, new_avd_alloc, 1)

        old_uname_pershoot = """void susfs_set_uname(void __user **user_info) {
\tstruct st_susfs_uname info = {0};

\tif (copy_from_user(&info, (struct st_susfs_uname __user*)*user_info, sizeof(info))) {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\tif (*info.release == '\\0' || *info.version == '\\0') {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\twrite_seqlock(&susfs_uname_seqlock);
\tif (!strcmp(info.release, "default")) {
\t\tstrscpy(my_uname.release, utsname()->release, __NEW_UTS_LEN);
\t\tis_susfs_uname_set = false;
\t} else {
\t\tstrscpy(my_uname.release, info.release, __NEW_UTS_LEN);
\t\tis_susfs_uname_set = true;
\t}
\tif (!strcmp(info.version, "default")) {
\t\tstrscpy(my_uname.version, utsname()->version, __NEW_UTS_LEN);
\t} else {
\t\tstrscpy(my_uname.version, info.version, __NEW_UTS_LEN);
\t\tis_susfs_uname_set = true;
\t}
\twrite_sequnlock(&susfs_uname_seqlock);"""

        new_uname_pershoot = """void susfs_set_uname(void __user **user_info) {
\tstruct st_susfs_uname info = {0};
\tchar def_release[__NEW_UTS_LEN + 1];
\tchar def_version[__NEW_UTS_LEN + 1];

\tif (copy_from_user(&info, (struct st_susfs_uname __user*)*user_info, sizeof(info))) {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\tif (*info.release == '\\0' || *info.version == '\\0') {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\tdown_read(&uts_sem);
\tstrscpy(def_release, utsname()->release, sizeof(def_release));
\tstrscpy(def_version, utsname()->version, sizeof(def_version));
\tup_read(&uts_sem);

\twrite_seqlock(&susfs_uname_seqlock);
\tif (!strcmp(info.release, "default")) {
\t\tstrscpy(my_uname.release, def_release, sizeof(my_uname.release));
\t\tis_susfs_uname_set = false;
\t} else {
\t\tstrscpy(my_uname.release, info.release, sizeof(my_uname.release));
\t\tis_susfs_uname_set = true;
\t}
\tif (!strcmp(info.version, "default")) {
\t\tstrscpy(my_uname.version, def_version, sizeof(my_uname.version));
\t} else {
\t\tstrscpy(my_uname.version, info.version, sizeof(my_uname.version));
\t\tis_susfs_uname_set = true;
\t}
\twrite_sequnlock(&susfs_uname_seqlock);"""

        old_uname_upstream = """void susfs_set_uname(void __user **user_info) {
\tstruct st_susfs_uname info = {0};

\tif (copy_from_user(&info, (struct st_susfs_uname __user*)*user_info, sizeof(info))) {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\tif (*info.release == '\\0' || *info.version == '\\0') {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\twrite_seqlock(&susfs_uname_seqlock);
\tif (!strcmp(info.release, "default")) {
\t\tstrscpy(my_uname.release, utsname()->release, __NEW_UTS_LEN);
\t} else {
\t\tstrscpy(my_uname.release, info.release, __NEW_UTS_LEN);
\t}
\tif (!strcmp(info.version, "default")) {
\t\tstrscpy(my_uname.version, utsname()->version, __NEW_UTS_LEN);
\t} else {
\t\tstrscpy(my_uname.version, info.version, __NEW_UTS_LEN);
\t}
\twrite_sequnlock(&susfs_uname_seqlock);"""

        new_uname_upstream = """void susfs_set_uname(void __user **user_info) {
\tstruct st_susfs_uname info = {0};
\tchar def_release[__NEW_UTS_LEN + 1];
\tchar def_version[__NEW_UTS_LEN + 1];

\tif (copy_from_user(&info, (struct st_susfs_uname __user*)*user_info, sizeof(info))) {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\tif (*info.release == '\\0' || *info.version == '\\0') {
\t\tinfo.err = -EFAULT;
\t\tgoto out_copy_to_user;
\t}

\tdown_read(&uts_sem);
\tstrscpy(def_release, utsname()->release, sizeof(def_release));
\tstrscpy(def_version, utsname()->version, sizeof(def_version));
\tup_read(&uts_sem);

\twrite_seqlock(&susfs_uname_seqlock);
\tif (!strcmp(info.release, "default")) {
\t\tstrscpy(my_uname.release, def_release, sizeof(my_uname.release));
\t} else {
\t\tstrscpy(my_uname.release, info.release, sizeof(my_uname.release));
\t}
\tif (!strcmp(info.version, "default")) {
\t\tstrscpy(my_uname.version, def_version, sizeof(my_uname.version));
\t} else {
\t\tstrscpy(my_uname.version, info.version, sizeof(my_uname.version));
\t}
\twrite_sequnlock(&susfs_uname_seqlock);"""

        if old_uname_pershoot in src:
            src = src.replace(old_uname_pershoot, new_uname_pershoot, 1)
        elif old_uname_upstream in src:
            src = src.replace(old_uname_upstream, new_uname_upstream, 1)
        else:
            raise SystemExit("ERROR: susfs_set_uname() anchor not found in fs/susfs.c")

        src = src.replace(
            "\t\tstrscpy(tmp->release, my_uname.release, __NEW_UTS_LEN);\n"
            "\t\tstrscpy(tmp->version, my_uname.version, __NEW_UTS_LEN);",
            "\t\tstrscpy(tmp->release, my_uname.release, sizeof(tmp->release));\n"
            "\t\tstrscpy(tmp->version, my_uname.version, sizeof(tmp->version));",
            1,
        )

        old_bc_decl = "static DEFINE_SEQLOCK(susfs_fake_cmdline_or_bootconfig_seqlock);"
        new_bc_decl = (
            "static DEFINE_SEQLOCK(susfs_fake_cmdline_or_bootconfig_seqlock);\n"
            "static DEFINE_MUTEX(susfs_bootconfig_mutex);"
        )
        if old_bc_decl not in src:
            raise SystemExit("ERROR: bootconfig seqlock anchor not found in fs/susfs.c")
        src = src.replace(old_bc_decl, new_bc_decl, 1)

        old_bc_body = """\tif (!fake_cmdline_or_bootconfig) {
\t\tfake_cmdline_or_bootconfig = (char *)kzalloc(SUSFS_FAKE_CMDLINE_OR_BOOTCONFIG_SIZE, GFP_KERNEL);
\t\tif (!fake_cmdline_or_bootconfig) {
\t\t\tinfo->err = -ENOMEM;
\t\t\tgoto out_copy_to_user;
\t\t}
\t}

\twrite_seqlock(&susfs_fake_cmdline_or_bootconfig_seqlock);
\tstrscpy(fake_cmdline_or_bootconfig,
\t\t\tinfo->fake_cmdline_or_bootconfig,
\t\t\tSUSFS_FAKE_CMDLINE_OR_BOOTCONFIG_SIZE - 1);
\twrite_sequnlock(&susfs_fake_cmdline_or_bootconfig_seqlock);"""

        new_bc_body = """\tmutex_lock(&susfs_bootconfig_mutex);
\tif (!fake_cmdline_or_bootconfig) {
\t\tchar *tmp_bc = kzalloc(SUSFS_FAKE_CMDLINE_OR_BOOTCONFIG_SIZE, GFP_KERNEL);
\t\tif (!tmp_bc) {
\t\t\tmutex_unlock(&susfs_bootconfig_mutex);
\t\t\tinfo->err = -ENOMEM;
\t\t\tgoto out_copy_to_user;
\t\t}
\t\tsmp_store_release(&fake_cmdline_or_bootconfig, tmp_bc);
\t}

\twrite_seqlock(&susfs_fake_cmdline_or_bootconfig_seqlock);
\tstrscpy(fake_cmdline_or_bootconfig,
\t\t\tinfo->fake_cmdline_or_bootconfig,
\t\t\tSUSFS_FAKE_CMDLINE_OR_BOOTCONFIG_SIZE);
\twrite_sequnlock(&susfs_fake_cmdline_or_bootconfig_seqlock);
\tmutex_unlock(&susfs_bootconfig_mutex);"""

        if old_bc_body not in src:
            raise SystemExit("ERROR: susfs_set_cmdline_or_bootconfig() anchor not found in fs/susfs.c")
        src = src.replace(old_bc_body, new_bc_body, 1)

        old_bc_reader = """\tdo {
\t\tseq = read_seqbegin(&susfs_fake_cmdline_or_bootconfig_seqlock);
\t\tstrscpy(buf, fake_cmdline_or_bootconfig, SUSFS_FAKE_CMDLINE_OR_BOOTCONFIG_SIZE);
\t} while (read_seqretry(&susfs_fake_cmdline_or_bootconfig_seqlock, seq));"""

        new_bc_reader = """\t{
\t\tchar *bc_src = smp_load_acquire(&fake_cmdline_or_bootconfig);
\t\tif (!bc_src) {
\t\t\tkfree(buf);
\t\t\treturn;
\t\t}
\t\tdo {
\t\t\tseq = read_seqbegin(&susfs_fake_cmdline_or_bootconfig_seqlock);
\t\t\tstrscpy(buf, bc_src, SUSFS_FAKE_CMDLINE_OR_BOOTCONFIG_SIZE);
\t\t} while (read_seqretry(&susfs_fake_cmdline_or_bootconfig_seqlock, seq));
\t}"""
        if old_bc_reader in src:
            src = src.replace(old_bc_reader, new_bc_reader, 1)

        old_wd_err1 = """\tif (!wd->inode) {
\t\tSUSFS_LOGE("wd->inode is NULL\\n");
\t\tpath_put(&wd->kpath);
\t\treturn -ENOENT;
\t}"""
        new_wd_err1 = """\tif (!wd->inode) {
\t\tSUSFS_LOGE("wd->inode is NULL\\n");
\t\tpath_put(&wd->kpath);
\t\tmemset(&wd->kpath, 0, sizeof(wd->kpath));
\t\treturn -ENOENT;
\t}"""
        if old_wd_err1 not in src:
            raise SystemExit("ERROR: watch_one_dir err1 anchor not found in fs/susfs.c")
        src = src.replace(old_wd_err1, new_wd_err1, 1)

        old_wd_err2 = """\t\tiput(wd->inode);
\t\twd->inode = NULL;
\t\tpath_put(&wd->kpath);
\t\treturn ret;"""
        new_wd_err2 = """\t\tiput(wd->inode);
\t\twd->inode = NULL;
\t\tpath_put(&wd->kpath);
\t\tmemset(&wd->kpath, 0, sizeof(wd->kpath));
\t\treturn ret;"""
        if old_wd_err2 not in src:
            raise SystemExit("ERROR: watch_one_dir err2 anchor not found in fs/susfs.c")
        src = src.replace(old_wd_err2, new_wd_err2, 1)

        old_dom_err = """\tif (!susfs_is_current_ksu_domain()) {
\t\tSUSFS_LOGE("domain is not ksu, exiting the thread\\n");
\t\treturn -EINVAL;
\t}"""
        new_dom_err = """\tif (!susfs_is_current_ksu_domain()) {
\t\tSUSFS_LOGE("domain is not ksu, exiting the thread\\n");
\t\tif (static_key_enabled(&susfs_is_sdcard_android_data_not_decrypted))
\t\t\tstatic_branch_disable(&susfs_is_sdcard_android_data_not_decrypted);
\t\treturn -EINVAL;
\t}"""
        if old_dom_err not in src:
            raise SystemExit("ERROR: susfs_sdcard_monitor_fn domain check anchor not found in fs/susfs.c")
        src = src.replace(old_dom_err, new_dom_err, 1)

    # 1c. Phase 2 suspend / freezable-wq / RCU / NULL-safety hardening in fs/susfs.c
    if "NX789J_AUDIT_SUSFS_SUSPEND_FIXED" not in src:
        # Defensive NULL checks on inode, i_mapping, and i_sb in hot VFS path
        old_is_sus = """\tif (!inode->i_mapping) {
\t\tSUSFS_LOGE("inode->i_mapping is NULL\\n");
\t\treturn false;
\t}

\tif (inode->i_sb->s_magic == FUSE_SUPER_MAGIC) {"""
        new_is_sus = """\t/* NX789J_AUDIT_SUSFS_SUSPEND_FIXED */
\tif (unlikely(!inode || !inode->i_mapping || !inode->i_sb)) {
\t\treturn false;
\t}

\tif (inode->i_sb->s_magic == FUSE_SUPER_MAGIC) {"""
        if old_is_sus not in src:
            raise SystemExit("ERROR: susfs_is_inode_sus_path() NULL guard anchor not found in fs/susfs.c")
        src = src.replace(old_is_sus, new_is_sus, 1)

        # Fast-path skip in susfs_run_sus_path_loop() when list empty or ksu_cred uninitialized,
        # and guard inode->i_sb before FUSE_SUPER_MAGIC check
        old_loop_head = """static void susfs_run_sus_path_loop(void) {
\tstruct st_susfs_sus_path_list *cursor = NULL;
\tstruct path path;
\tstruct inode *inode;
\tstruct fuse_inode *fi = NULL;
\tconst struct cred *saved = override_creds(ksu_cred);
\tint srcu_idx = srcu_read_lock(&susfs_srcu_sus_path_loop);"""
        new_loop_head = """static void susfs_run_sus_path_loop(void) {
\tstruct st_susfs_sus_path_list *cursor = NULL;
\tstruct path path;
\tstruct inode *inode;
\tstruct fuse_inode *fi = NULL;
\tconst struct cred *saved;
\tint srcu_idx;

\tif (list_empty(&LH_SUS_PATH_LOOP) || unlikely(!ksu_cred))
\t\treturn;

\tsaved = override_creds(ksu_cred);
\tsrcu_idx = srcu_read_lock(&susfs_srcu_sus_path_loop);"""
        if old_loop_head not in src:
            raise SystemExit("ERROR: susfs_run_sus_path_loop() header anchor not found in fs/susfs.c")
        src = src.replace(old_loop_head, new_loop_head, 1)

        src = src.replace(
            "\t\t\tif (!inode || !inode->i_mapping) {\n"
            "\t\t\t\tSUSFS_LOGE(\"inode || inode->i_mapping is NULL\\n\");",
            "\t\t\tif (!inode || !inode->i_mapping || !inode->i_sb) {\n"
            "\t\t\t\tSUSFS_LOGE(\"inode || inode->i_mapping || inode->i_sb is NULL\\n\");",
            1,
        )

        # Use passive FS_OPEN instead of synchronous FS_OPEN_PERM permission-event hook
        # on /data/media/0 and run sdcard cleanup on system_freezable_wq so static_branch_disable()
        # (cpus_read_lock + stop_machine) never races with s2idle suspend / CPU hotplug.
        old_mask = ".mask = (FS_EVENT_ON_CHILD | FS_ISDIR | FS_OPEN_PERM)"
        new_mask = ".mask = (FS_EVENT_ON_CHILD | FS_ISDIR | FS_OPEN)"
        if old_mask in src:
            src = src.replace(old_mask, new_mask, 1)

        old_qdw = "queue_delayed_work(system_unbound_wq, &sdcard_cleanup_dwork, 5 * HZ);"
        new_qdw = "queue_delayed_work(system_freezable_wq, &sdcard_cleanup_dwork, 5 * HZ);"
        if old_qdw not in src:
            raise SystemExit("ERROR: sdcard_cleanup_dwork queue_delayed_work anchor not found in fs/susfs.c")
        src = src.replace(old_qdw, new_qdw, 1)

        # Eliminate redundant blocking synchronize_rcu() before kfree_rcu(old_bitmap, rcu)
        # and guard NULL old_bitmap on first filter installation.
        old_rcu_free = "\tsynchronize_rcu();\n\tkfree_rcu(old_bitmap, rcu);"
        new_rcu_free = "\tif (old_bitmap)\n\t\tkfree_rcu(old_bitmap, rcu);"
        n_rcu = src.count(old_rcu_free)
        if n_rcu > 0:
            src = src.replace(old_rcu_free, new_rcu_free)
            print(f"[+] Replaced {n_rcu} redundant synchronize_rcu()+kfree_rcu(old_bitmap) site(s) in fs/susfs.c")

    with open(susfs_c, "w", encoding="utf-8") as fh:
        fh.write(src)
    print("[+] Hardened fs/susfs.c (fsnotify/freezable-wq, passive FS_OPEN, .bss sizing, AVD cap/GFP, uts_sem, bootconfig mutex, RCU/NULL guards)")

    # Parenthesize SUSFS inode test macros in include/linux/susfs_def.h
    susfs_def_h = os.path.join(common_dir, "include", "linux", "susfs_def.h")
    if os.path.isfile(susfs_def_h):
        dh = open(susfs_def_h, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_SUSFS_DEF_PAREN" not in dh:
            old_macros = """#define SUSFS_IS_INODE_SUS_MAP(inode) \\
\t\tinode && inode->i_mapping && \\
\t\tunlikely(test_bit(AS_FLAGS_SUS_MAP, &inode->i_mapping->flags)) && \\
\t\tsusfs_is_current_proc_umounted_app()

#define SUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(inode) \\
\t\tinode && inode->i_mapping && \\
\t\tunlikely(test_bit(AS_FLAGS_OPEN_REDIRECT, &inode->i_mapping->flags))

#define SUSFS_IS_INODE_OPEN_REDIRECT(inode) \\
\t\tinode && inode->i_mapping && \\
\t\tunlikely(test_bit(AS_FLAGS_OPEN_REDIRECT, &inode->i_mapping->flags)) && \\
\t\tsusfs_is_current_proc_umounted_app()"""
            new_macros = """/* NX789J_AUDIT_SUSFS_DEF_PAREN */
#define SUSFS_IS_INODE_SUS_MAP(inode) \\
\t\t((inode) && (inode)->i_mapping && \\
\t\tunlikely(test_bit(AS_FLAGS_SUS_MAP, &(inode)->i_mapping->flags)) && \\
\t\tsusfs_is_current_proc_umounted_app())

#define SUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(inode) \\
\t\t((inode) && (inode)->i_mapping && \\
\t\tunlikely(test_bit(AS_FLAGS_OPEN_REDIRECT, &(inode)->i_mapping->flags)))

#define SUSFS_IS_INODE_OPEN_REDIRECT(inode) \\
\t\t((inode) && (inode)->i_mapping && \\
\t\tunlikely(test_bit(AS_FLAGS_OPEN_REDIRECT, &(inode)->i_mapping->flags)) && \\
\t\tsusfs_is_current_proc_umounted_app())"""
            if old_macros in dh:
                dh = dh.replace(old_macros, new_macros, 1)
                with open(susfs_def_h, "w", encoding="utf-8") as fh:
                    fh.write(dh)
                print("[+] Parenthesized SUSFS inode test macros in include/linux/susfs_def.h")


def patch_susfs_vfs_hardening(common_dir: str) -> None:
    """Fix critical VFS / RCU / NULL-deref / refcount / readdir-lock bugs introduced by
    SUSFS v2.4.0 across fs/namei.c, fs/open.c, fs/readdir.c, mm/memory.c, fs/namespace.c,
    and security/selinux/hooks.c (only runs when SUSFS hooks are present)."""
    if not os.path.isfile(os.path.join(common_dir, "fs", "susfs.c")):
        print("[*] fs/susfs.c absent (ksun-only or vanilla); skipping SUSFS VFS hook hardening")
        return

    # 1. fs/open.c::do_faccessat() — prevent putname(ERR_PTR) kernel panic when getname_flags fails
    open_c = os.path.join(common_dir, "fs", "open.c")
    if os.path.isfile(open_c):
        src = open(open_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_OPEN_FACCESSAT_FIXED" not in src and "ksu_handle_faccessat(&dfd, &fname" in src:
            old_fa = """#ifdef CONFIG_KSU_SUSFS
\tfname = getname_flags(filename, lookup_flags, NULL);

\tif (likely(susfs_is_current_proc_no_su()))
\t\tgoto orig_flow;

\tif (static_branch_likely(&ksu_su_compat_enabled)) {
\t\tif (unlikely(__ksu_is_allow_uid_for_current(current_uid().val)))
\t\t\tksu_handle_faccessat(&dfd, &fname, &mode, NULL);
\t}

orig_flow:
\tres = filename_lookup(dfd, fname, lookup_flags, &path, NULL);
\tputname(fname);
#else"""
            new_fa = """#ifdef CONFIG_KSU_SUSFS
\t/* NX789J_AUDIT_OPEN_FACCESSAT_FIXED */
\tfname = getname_flags(filename, lookup_flags, NULL);
\tif (IS_ERR(fname)) {
\t\tres = PTR_ERR(fname);
\t\tgoto out;
\t}

\tif (likely(susfs_is_current_proc_no_su()))
\t\tgoto orig_flow;

\tif (static_branch_likely(&ksu_su_compat_enabled)) {
\t\tif (unlikely(__ksu_is_allow_uid_for_current(current_uid().val)))
\t\t\tksu_handle_faccessat(&dfd, &fname, &mode, NULL);
\t}

orig_flow:
\tif (IS_ERR(fname)) {
\t\tres = PTR_ERR(fname);
\t\tgoto out;
\t}
\tres = filename_lookup(dfd, fname, lookup_flags, &path, NULL);
\tputname(fname);
#else"""
            if old_fa not in src:
                raise SystemExit("ERROR: Expected SUSFS do_faccessat() block not found in fs/open.c")
            src = src.replace(old_fa, new_fa, 1)
            with open(open_c, "w", encoding="utf-8") as fh:
                fh.write(src)
            print("[+] Fixed IS_ERR(fname) -> putname(ERR_PTR) panic in fs/open.c::do_faccessat()")

    # 2. fs/namei.c — eliminate illegal d_lookup_done() under LOOKUP_RCU, snapshot d_inode with
    #    READ_ONCE() to close RCU TOCTOU NULL derefs, and NULL-guard path.dentry in OPEN_REDIRECT
    namei_c = os.path.join(common_dir, "fs", "namei.c")
    if os.path.isfile(namei_c):
        src = open(namei_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_NAMEI_RCU_FIXED" not in src and "susfs_is_inode_sus_path" in src:
            # 2a. lookup_fast LOOKUP_RCU: remove illegal d_lookup_done() under RCU & use READ_ONCE
            old_rcu_fast = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\t\tif (is_nd_state_lookup_last_and_open_last && dentry && !IS_ERR(dentry) && dentry->d_inode &&
\t\t\tsusfs_is_inode_sus_path(dentry->d_inode))
\t\t{
\t\t\tif (d_in_lookup(dentry))
\t\t\t\td_lookup_done(dentry);
\t\t\t// no dput() here, __d_lookup_rcu() does not take the dentry->d_lockref.count
\t\t\tdentry = NULL;
\t\t}
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_PATH"""
            new_rcu_fast = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\t\t/* NX789J_AUDIT_NAMEI_RCU_FIXED */
\t\tif (is_nd_state_lookup_last_and_open_last && dentry && !IS_ERR(dentry)) {
\t\t\tstruct inode *sus_inode = READ_ONCE(dentry->d_inode);
\t\t\tif (sus_inode && susfs_is_inode_sus_path(sus_inode)) {
\t\t\t\t/* Never call d_lookup_done() or dput() under LOOKUP_RCU without a refcount */
\t\t\t\tdentry = NULL;
\t\t\t}
\t\t}
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_PATH"""
            if old_rcu_fast not in src:
                raise SystemExit("ERROR: Expected LOOKUP_RCU SUSFS block not found in fs/namei.c::lookup_fast()")
            src = src.replace(old_rcu_fast, new_rcu_fast, 1)

            # 2b. link_path_walk: guard dentry != NULL and READ_ONCE(dentry->d_inode) under RCU
            old_lpw = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\t\tstruct dentry *dentry = nd->path.dentry;

\t\tif (dentry->d_inode && susfs_is_inode_sus_path(dentry->d_inode)) {
\t\t\t// - No need to dput() here
\t\t\t// - return -ENOENT here since it is walking the sub path of sus path
\t\t\treturn -ENOENT;
\t\t}
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_PATH"""
            new_lpw = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\t\tstruct dentry *dentry = nd->path.dentry;
\t\tstruct inode *sus_inode = dentry ? READ_ONCE(dentry->d_inode) : NULL;

\t\tif (sus_inode && susfs_is_inode_sus_path(sus_inode)) {
\t\t\t// - No need to dput() here
\t\t\t// - return -ENOENT here since it is walking the sub path of sus path
\t\t\treturn -ENOENT;
\t\t}
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_PATH"""
            if old_lpw not in src:
                raise SystemExit("ERROR: Expected link_path_walk() SUSFS block not found in fs/namei.c")
            src = src.replace(old_lpw, new_lpw, 1)

            # 2c. lookup_dcache: READ_ONCE(dentry->d_inode)
            old_ldc = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\tif (dentry && !IS_ERR(dentry) && dentry->d_inode && susfs_is_inode_sus_path(dentry->d_inode)) {
\t\tif (d_in_lookup(dentry))
\t\t\td_lookup_done(dentry);
\t\tdput(dentry);
\t\treturn NULL;
\t}
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_PATH"""
            new_ldc = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\tif (dentry && !IS_ERR(dentry)) {
\t\tstruct inode *sus_inode = READ_ONCE(dentry->d_inode);
\t\tif (sus_inode && susfs_is_inode_sus_path(sus_inode)) {
\t\t\tif (d_in_lookup(dentry))
\t\t\t\td_lookup_done(dentry);
\t\t\tdput(dentry);
\t\t\treturn NULL;
\t\t}
\t}
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_PATH"""
            if old_ldc not in src:
                raise SystemExit("ERROR: Expected lookup_dcache() SUSFS block not found in fs/namei.c")
            src = src.replace(old_ldc, new_ldc, 1)

            # 2d. OPEN_REDIRECT sites (do_tmpfile, do_o_path, path_openat): guard path.dentry != NULL
            src = src.replace(
                "\tif ((likely(!error) && !is_nd_state_root_preset) &&\n"
                "\t\tSUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(path.dentry->d_inode))",
                "\tif ((likely(!error) && !is_nd_state_root_preset && path.dentry) &&\n"
                "\t\tSUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(path.dentry->d_inode))",
                1,
            )
            src = src.replace(
                "\t\tif (!is_nd_state_root_preset &&\n"
                "\t\t\tSUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(path.dentry->d_inode))",
                "\t\tif (!is_nd_state_root_preset && path.dentry &&\n"
                "\t\t\tSUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(path.dentry->d_inode))",
                1,
            )
            src = src.replace(
                "\t\tif (!error && !is_nd_state_root_preset &&\n"
                "\t\t\tSUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(nd->path.dentry->d_inode))",
                "\t\tif (!error && !is_nd_state_root_preset && nd->path.dentry &&\n"
                "\t\t\tSUSFS_IS_INODE_OPEN_REDIRECT_WITHOUT_UID_CHECK(nd->path.dentry->d_inode))",
                1,
            )

            with open(namei_c, "w", encoding="utf-8") as fh:
                fh.write(src)
            print("[+] Hardened fs/namei.c (removed RCU d_lookup_done, added READ_ONCE(d_inode) & OPEN_REDIRECT NULL guards)")

    # 3. fs/readdir.c — skip ilookup()/iput() completely for root/system/vendor daemons (uid < 10000)
    #    to eliminate inode_hash_lock contention & synchronous evict_inode() inside iterate_dir()
    readdir_c = os.path.join(common_dir, "fs", "readdir.c")
    if os.path.isfile(readdir_c):
        src = open(readdir_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_READDIR_UID_FASTPATH" not in src and "ilookup(buf->sb, ino)" in src:
            old_rd = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\tinode = ilookup(buf->sb, ino);"""
            new_rd = """#ifdef CONFIG_KSU_SUSFS_SUS_PATH
\t/* NX789J_AUDIT_READDIR_UID_FASTPATH */
\tif (likely(!susfs_is_current_app_uid()) || unlikely(!buf->sb))
\t\tgoto orig_flow;
\tinode = ilookup(buf->sb, ino);"""
            n_rd = src.count(old_rd)
            if n_rd < 5:
                raise SystemExit(f"ERROR: Expected 5 ilookup(buf->sb, ino) sites in fs/readdir.c, found {n_rd}")
            src = src.replace(old_rd, new_rd)
            with open(readdir_c, "w", encoding="utf-8") as fh:
                fh.write(src)
            print(f"[+] Added app-UID fast-path before ilookup()/iput() at {n_rd} site(s) in fs/readdir.c")

    # 4. mm/memory.c::__access_remote_vm() — fix dead pre-GUP vma check (move post-GUP + put_page)
    mem_c = os.path.join(common_dir, "mm", "memory.c")
    if os.path.isfile(mem_c):
        src = open(mem_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_MM_ACCESS_REMOTE_VM_FIXED" not in src and "SUSFS_IS_INODE_SUS_MAP" in src:
            old_mm = """#ifdef CONFIG_KSU_SUSFS_SUS_MAP
\t\tstruct page *page = NULL;

\t\tif (vma && vma->vm_file && SUSFS_IS_INODE_SUS_MAP(file_inode(vma->vm_file)))
\t\t\tbreak;
\t\t
\t\tpage = get_user_page_vma_remote(mm, addr,
\t\t\t\t\t\t\t     gup_flags, &vma);
#else"""
            new_mm = """#ifdef CONFIG_KSU_SUSFS_SUS_MAP
\t\t/* NX789J_AUDIT_MM_ACCESS_REMOTE_VM_FIXED */
\t\tstruct page *page = get_user_page_vma_remote(mm, addr,
\t\t\t\t\t\t\t     gup_flags, &vma);
\t\tif (!IS_ERR_OR_NULL(page) && vma && vma->vm_file &&
\t\t    SUSFS_IS_INODE_SUS_MAP(file_inode(vma->vm_file))) {
\t\t\tput_page(page);
\t\t\tbreak;
\t\t}
#else"""
            if old_mm not in src:
                # Tolerate minor trailing whitespace variation on blank line
                old_mm_alt = old_mm.replace("\n\t\t\n", "\n\n")
                if old_mm_alt in src:
                    old_mm = old_mm_alt
                else:
                    raise SystemExit("ERROR: Expected SUS_MAP block not found in mm/memory.c::__access_remote_vm()")
            src = src.replace(old_mm, new_mm, 1)
            with open(mem_c, "w", encoding="utf-8") as fh:
                fh.write(src)
            print("[+] Fixed post-GUP vma check + put_page() in mm/memory.c::__access_remote_vm()")

    # 5. fs/namespace.c::susfs_get_non_sus_vfsmnt_from_vfsmnt() — fix refcount underflow on fallback return
    ns_c = os.path.join(common_dir, "fs", "namespace.c")
    if os.path.isfile(ns_c):
        src = open(ns_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_NS_VFSMNT_REF_FIXED" not in src and "susfs_get_non_sus_vfsmnt_from_vfsmnt" in src:
            old_ns = """\tif (!mnt->mnt.mnt_root || IS_ERR(mnt->mnt.mnt_root)) {
\t\tmntput(&mnt->mnt);
\t\tunlock_mount_hash();
\t\treturn vfsmnt;
\t}"""
            new_ns = """\t/* NX789J_AUDIT_NS_VFSMNT_REF_FIXED */
\tif (!mnt->mnt.mnt_root || IS_ERR(mnt->mnt.mnt_root)) {
\t\tmntput(&mnt->mnt);
\t\tmntget(vfsmnt);
\t\tif (vfsmnt->mnt_root && !IS_ERR(vfsmnt->mnt_root))
\t\t\tdget(vfsmnt->mnt_root);
\t\tunlock_mount_hash();
\t\treturn vfsmnt;
\t}"""
            if old_ns not in src:
                raise SystemExit("ERROR: Expected fallback block in fs/namespace.c::susfs_get_non_sus_vfsmnt_from_vfsmnt()")
            src = src.replace(old_ns, new_ns, 1)
            with open(ns_c, "w", encoding="utf-8") as fh:
                fh.write(src)
            print("[+] Fixed vfsmnt/mnt_root refcount balance in fs/namespace.c::susfs_get_non_sus_vfsmnt_from_vfsmnt()")

    # 6. security/selinux/hooks.c::susfs_selinux_inode_setxattr() — prevent str[size - 1] underflow when size == 0
    hooks_c = os.path.join(common_dir, "security", "selinux", "hooks.c")
    if os.path.isfile(hooks_c):
        src = open(hooks_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_SELINUX_SETXATTR_SIZE_FIXED" not in src and "susfs_selinux_inode_setxattr" in src:
            old_sx = """\t\t\tif (value) {
\t\t\t\tconst char *str = value;

\t\t\t\tif (str[size - 1] == '\\0')"""
            new_sx = """\t\t\t/* NX789J_AUDIT_SELINUX_SETXATTR_SIZE_FIXED */
\t\t\tif (value && size) {
\t\t\t\tconst char *str = value;

\t\t\t\tif (str[size - 1] == '\\0')"""
            # Replace inside susfs_selinux_inode_setxattr (or both if identical)
            if old_sx in src:
                src = src.replace(old_sx, new_sx)
                with open(hooks_c, "w", encoding="utf-8") as fh:
                    fh.write(src)
                print("[+] Guarded size == 0 underflow in security/selinux/hooks.c setxattr audit path")


def patch_ksun_suspend_and_selinux(ksun_dir: str) -> None:
    """Move susfs_extra_works off non-freezable system_wq onto system_freezable_wq so
    kern_path() never stalls in D-state against frozen FUSE daemons during s2idle/suspend,
    and NULL-guard backup_sepolicy in selinux_hide.c::my_setprocattr()."""
    for rel in ("kernel/hook/setuid_hook.c", "kernel/supercall/dispatch.c"):
        path = os.path.join(ksun_dir, rel)
        if not os.path.isfile(path):
            continue
        src = open(path, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_FREEZABLE_SUSFS_WQ" in src:
            continue
        if "schedule_work(&susfs_extra_works);" not in src:
            continue
        count = src.count("schedule_work(&susfs_extra_works);")
        src = src.replace(
            "schedule_work(&susfs_extra_works);",
            "/* NX789J_AUDIT_FREEZABLE_SUSFS_WQ */ queue_work(system_freezable_wq, &susfs_extra_works);",
        )
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(src)
        print(f"[+] Switched {count} schedule_work(&susfs_extra_works) site(s) to system_freezable_wq in {rel}")

    sh_c = os.path.join(ksun_dir, "kernel", "feature", "selinux_hide.c")
    if os.path.isfile(sh_c):
        src = open(sh_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_SELINUX_HIDE_NULL_GUARD" not in src:
            old_sp = """        if (error == -EAGAIN) {
            // stale type mark, use the dual parse
            error2 = __security_context_to_sid_with_policy(backup_sepolicy,"""
            new_sp = """        /* NX789J_AUDIT_SELINUX_HIDE_NULL_GUARD */
        if (error == -EAGAIN && backup_sepolicy) {
            // stale type mark, use the dual parse
            error2 = __security_context_to_sid_with_policy(backup_sepolicy,"""
            if old_sp in src:
                src = src.replace(old_sp, new_sp, 1)
                with open(sh_c, "w", encoding="utf-8") as fh:
                    fh.write(src)
                print("[+] Added backup_sepolicy NULL guard in kernel/feature/selinux_hide.c::my_setprocattr()")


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
            memcpy(release_buf, toolkit_orig_release, sizeof(release_buf));
            memcpy(version_buf, toolkit_orig_version, sizeof(version_buf));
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
            memcpy(release_buf, toolkit_orig_release, sizeof(release_buf));
            memcpy(version_buf, toolkit_orig_version, sizeof(version_buf));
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


def patch_ksun_app_profile(ksun_dir: str) -> None:
    ap_c = os.path.join(ksun_dir, "kernel", "policy", "app_profile.c")
    if not os.path.isfile(ap_c):
        print(f"[!] {ap_c} not found; skipping app_profile.c fix")
        return

    src = open(ap_c, "r", encoding="utf-8").read()
    if "NX789J_AUDIT_APP_PROFILE_FIXED" in src:
        print("[*] KernelSU-Next app_profile.c fixes already applied")
        return

    old_ucounts = """#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 14, 0)
    if (set_cred_ucounts(cred)) {
        goto out_abort_creds;
    }
#endif"""
    new_ucounts = """/* NX789J_AUDIT_APP_PROFILE_FIXED */
#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 14, 0)
    ret = set_cred_ucounts(cred);
    if (ret) {
        pr_err("set_cred_ucounts failed: %d\\n", ret);
        goto out_abort_creds;
    }
#endif"""
    if old_ucounts not in src:
        raise SystemExit("ERROR: Expected set_cred_ucounts() block not found in app_profile.c")
    src = src.replace(old_ucounts, new_ucounts, 1)

    old_cap = "    u64 cap_for_ksud = profile->capabilities.effective | CAP_DAC_READ_SEARCH;"
    new_cap = "    u64 cap_for_ksud = profile->capabilities.effective | BIT_ULL(CAP_DAC_READ_SEARCH);"
    if old_cap not in src:
        raise SystemExit("ERROR: Expected CAP_DAC_READ_SEARCH bitmask line not found in app_profile.c")
    src = src.replace(old_cap, new_cap, 1)

    with open(ap_c, "w", encoding="utf-8") as fh:
        fh.write(src)
    print("[+] Fixed CAP_DAC_READ_SEARCH bitmask and set_cred_ucounts() error return in app_profile.c")


def patch_ksun_seccomp_preserve(ksun_dir: str) -> None:
    """Preserve Android seccomp filters (mode=2) when KSU grants root, whitelisting
    only the syscalls root tools need via ksu_seccomp_allow_cache(), and remove the
    fragile disable_seccomp() fake-task_struct teardown + unguarded scan_call_to()."""
    syscalls = (
        "reboot",
        "setns", "unshare", "mount", "umount2",
        "pivot_root", "chroot",
        "setgid", "setuid", "setresgid", "setresuid", "setgroups",
        "capset", "syslog",
    )
    optional_syscalls = (
        "fsopen", "fsconfig", "fsmount", "move_mount", "open_tree", "mount_setattr",
    )
    block_tpl = "\n".join(
        [
            "{i}if (current->sighand) {{",
            "{i}    spin_lock_irq(&current->sighand->siglock);",
            "{i}    if (current->seccomp.mode == SECCOMP_MODE_FILTER &&",
            "{i}        current->seccomp.filter) {{",
        ]
        + [f"{{i}}        ksu_seccomp_allow_cache(current->seccomp.filter, __NR_{nr});" for nr in syscalls]
        + [
            f"#ifdef __NR_{nr}\n{{i}}        ksu_seccomp_allow_cache(current->seccomp.filter, __NR_{nr});\n#endif"
            for nr in optional_syscalls
        ]
        + [
            "{i}    }}",
            "{i}    spin_unlock_irq(&current->sighand->siglock);",
            "{i}}}",
        ]
    )
    guarded_re = re.compile(
        r"^([ \t]*)if \(likely\(test_thread_flag\(TIF_SECCOMP\)\)\)\n"
        r"[ \t]*disable_seccomp\(\);[ \t]*$",
        re.M,
    )
    bare_re = re.compile(r"^([ \t]*)disable_seccomp\(\);[ \t]*$", re.M)
    extern_re = re.compile(r"^extern void disable_seccomp\(void\);\n", re.M)
    defn_re = re.compile(r"^(?:static )?void disable_seccomp\(void\)\s*\n\{", re.M)
    inc = '#include "infra/seccomp_cache.h"\n'

    total_sites = 0
    for rel in ("kernel/hook/setuid_hook.c", "kernel/policy/app_profile.c"):
        path = os.path.join(ksun_dir, rel)
        if not os.path.isfile(path):
            continue
        s = open(path, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_SECCOMP_PRESERVED" in s:
            continue
        sites = len(bare_re.findall(s))
        if sites == 0 and "disable_seccomp" not in s:
            continue

        s = guarded_re.sub(lambda m: block_tpl.format(i=m.group(1)), s)
        s = bare_re.sub(lambda m: block_tpl.format(i=m.group(1)), s)
        s = extern_re.sub("", s)

        m_def = defn_re.search(s)
        if m_def:
            depth = 0
            start = s.index("{", m_def.start())
            end = -1
            for j in range(start, len(s)):
                if s[j] == "{":
                    depth += 1
                elif s[j] == "}":
                    depth -= 1
                    if depth == 0:
                        end = j + 1
                        while end < len(s) and s[end] == "\n":
                            end += 1
                        break
            if end == -1:
                raise SystemExit(f"ERROR: Could not brace-match disable_seccomp() in {rel}")
            s = s[: m_def.start()] + "/* NX789J_AUDIT_SECCOMP_PRESERVED */\n" + s[end:]
        else:
            s = "/* NX789J_AUDIT_SECCOMP_PRESERVED */\n" + s

        # Clean up dead NEED_BACKPORT_COMPAT / has_call_to_spin_lock / scan_call_to in app_profile.c
        if rel.endswith("app_profile.c"):
            s = re.sub(
                r"#if NEED_BACKPORT_COMPAT\nstatic bool has_call_to_spin_lock = false;\n#endif\n*",
                "",
                s,
            )
            s = re.sub(
                r"void __init ksu_app_profile_init\(void\)\n\{\n#if NEED_BACKPORT_COMPAT.*?#endif\n\}",
                "void __init ksu_app_profile_init(void)\n{\n}",
                s,
                flags=re.S,
            )

        if inc not in s:
            for anchor in ('#include "infra/symbol_resolver.h"\n', '#include "infra/ksu_hook.h"\n'):
                if anchor in s:
                    s = s.replace(anchor, anchor + inc, 1)
                    break
            else:
                m_inc = re.search(r"^#include [^\n]*\n", s, re.M)
                if m_inc:
                    s = s[: m_inc.end()] + inc + s[m_inc.end() :]

        if "#include <linux/unistd.h>" not in s and "#include <asm/unistd.h>" not in s:
            m_inc = re.search(r"^#include [^\n]*\n", s, re.M)
            if m_inc:
                s = s[: m_inc.end()] + "#include <linux/unistd.h>\n" + s[m_inc.end() :]

        if re.search(r"\bdisable_seccomp\b", s):
            raise SystemExit(f"ERROR: disable_seccomp still referenced in {rel}")

        with open(path, "w", encoding="utf-8") as fh:
            fh.write(s)
        total_sites += sites
        print(f"[+] Preserved seccomp filters at {sites} site(s) in {rel}")

    if total_sites:
        print(f"[+] Removed disable_seccomp() & scan_call_to(); preserved seccomp at {total_sites} site(s)")


def patch_selinux_dirty_edges(common_dir: str) -> None:
    svc_c = os.path.join(common_dir, "security", "selinux", "ss", "services.c")
    if not os.path.isfile(svc_c):
        print(f"[!] {svc_c} not found; skipping SELinux dirty-edge fix")
        return

    src = open(svc_c, "r", encoding="utf-8").read()
    if "selinux_mask_dirty_edges" in src:
        print("[*] SELinux dirty-edge helper already applied in services.c")
        return
    if "dirty_edges" not in src:
        print("[*] _hook dirty_edges block not present in services.c (NoMount/_hook disabled); skipping")
        return

    helper = """static inline void selinux_mask_dirty_edges(struct policydb *policydb,
\t\t\t\t\t    struct context *scontext,
\t\t\t\t\t    struct context *tcontext,
\t\t\t\t\t    u16 tclass,
\t\t\t\t\t    struct av_decision *avd)
{
\tstatic const char *const dirty_edges[][4] = {
\t\t{ "system_server", "system_server",   "process", "execmem" },
\t\t{ "zygote",        "adb_data_file",   "dir",     "search"  },
\t\t{ "system_server", "apk_data_file",   "file",    "execute" },
\t\t{ "zygote",        "system_lib_file", "file",    "execmod" },
\t};
\tconst char *cls, *stype, *ttype;
\tunsigned int i;

\tif (__kuid_val(current_uid()) < 2000 ||
\t    !tclass || tclass > policydb->p_classes.nprim ||
\t    !scontext->type || scontext->type > policydb->p_types.nprim ||
\t    !tcontext->type || tcontext->type > policydb->p_types.nprim)
\t\treturn;

\tcls = sym_name(policydb, SYM_CLASSES, tclass - 1);
\tstype = sym_name(policydb, SYM_TYPES, scontext->type - 1);
\tttype = sym_name(policydb, SYM_TYPES, tcontext->type - 1);
\tif (!cls || !stype || !ttype)
\t\treturn;

\tfor (i = 0; i < ARRAY_SIZE(dirty_edges); i++) {
\t\tstruct class_datum *cd;
\t\tstruct perm_datum *pd;

\t\tif (strcmp(stype, dirty_edges[i][0]) ||
\t\t    strcmp(ttype, dirty_edges[i][1]) ||
\t\t    strcmp(cls, dirty_edges[i][2]))
\t\t\tcontinue;

\t\tcd = policydb->class_val_to_struct[tclass - 1];
\t\tif (!cd)
\t\t\tbreak;
\t\tpd = symtab_search(&cd->permissions, dirty_edges[i][3]);
\t\tif (!pd && cd->comdatum)
\t\t\tpd = symtab_search(&cd->comdatum->permissions,
\t\t\t\t\t   dirty_edges[i][3]);
\t\tif (pd && pd->value >= 1 && pd->value <= 32)
\t\t\tavd->allowed &= ~((u32)1 << (pd->value - 1));
\t\tbreak;
\t}
}

"""

    anchor_fn = "void security_compute_av_user("
    if anchor_fn not in src:
        raise SystemExit("ERROR: security_compute_av_user() not found in services.c")
    src = src.replace(anchor_fn, helper + anchor_fn, 1)

    # Replace inline block inside security_compute_av_user() with call to selinux_mask_dirty_edges()
    # Note: function name deliberately contains 'dirty_edges' so verify_hook() stays green.
    inline_re = re.compile(
        r"\tif \(__kuid_val\(current_uid\(\)\) >= 2000 &&"
        r".*?avd->allowed &= ~\(\(u32\)1 << \(pd->value - 1\)\);\n"
        r"\t\t\tbreak;\n\t\t\}\n\t\}",
        re.S,
    )
    src, n_sub = inline_re.subn(
        "\tselinux_mask_dirty_edges(policydb, scontext, tcontext, tclass, avd);",
        src,
        count=1,
    )
    if n_sub != 1:
        raise SystemExit("ERROR: Inline dirty_edges block not found in security_compute_av_user()")

    # Also invoke inside susfs_security_compute_av_user() so apps (uid >= 10000) get masked too
    susfs_anchor = "\tsusfs_spoof_avd_allowed_rcu(scontext->type, tcontext->type, tclass, &avd->allowed);"
    if susfs_anchor in src:
        src = src.replace(
            susfs_anchor,
            susfs_anchor + "\n\tselinux_mask_dirty_edges(policydb, scontext, tcontext, tclass, avd);",
            1,
        )
        print("[+] Wired NULL-checked selinux_mask_dirty_edges() into BOTH security_compute_av_user() and susfs_security_compute_av_user()")
    else:
        print("[+] Wired NULL-checked selinux_mask_dirty_edges() into security_compute_av_user() (susfs helper absent)")

    with open(svc_c, "w", encoding="utf-8") as fh:
        fh.write(src)


def patch_pathhide_rcu(common_dir: str) -> None:
    ph_c = os.path.join(common_dir, "fs", "pathhide.c")
    if not os.path.isfile(ph_c):
        print(f"[!] {ph_c} not found; skipping pathhide RCU hardening")
        return

    src = open(ph_c, "r", encoding="utf-8").read()
    if "NX789J_AUDIT_PATHHIDE_RCU" in src:
        print("[*] fs/pathhide.c RCU hardening already applied")
        return

    if "#include <linux/rcupdate.h>" not in src:
        src = src.replace(
            "#include <linux/spinlock.h>\n",
            "#include <linux/rcupdate.h>\n#include <linux/mutex.h>\n",
            1,
        )

    old_match = """static char ph_rules[PH_MAX_RULES][PH_RULE_LEN];
static int  ph_nrules;
/* irqsave, not plain spin_lock: out of tree the readers below are reached from
 * kprobe handlers, which on arm64 run through el1_dbg() with interrupts disabled
 * and never restore DAIF_PROCCTX. A lock class taken both with interrupts on
 * (pathhide_ctl) and with them off is an inconsistent state lockdep reports on a
 * CONFIG_PROVE_LOCKING kernel, and the kprobes documentation asks for irqsave in
 * a handler regardless. In tree every caller is in process context and the saved
 * flags cost one register.
 */
static DEFINE_SPINLOCK(ph_lock);

static bool ph_match_str(const char *path)
{
\tunsigned long flags;
\tbool hit = false;
\tint i;

\tspin_lock_irqsave(&ph_lock, flags);
\tfor (i = 0; i < ph_nrules; i++) {
\t\tif (strstr(path, ph_rules[i])) {
\t\t\thit = true;
\t\t\tbreak;
\t\t}
\t}
\tspin_unlock_irqrestore(&ph_lock, flags);
\treturn hit;
}"""

    new_match = """/* NX789J_AUDIT_PATHHIDE_RCU */
struct ph_rule_set {
\tstruct rcu_head rcu;
\tint nrules;
\tchar rules[PH_MAX_RULES][PH_RULE_LEN];
};

static struct ph_rule_set __rcu *ph_active_set;
static int ph_nrules;
static DEFINE_MUTEX(ph_mutex);

static bool ph_match_str(const char *path)
{
\tstruct ph_rule_set *set;
\tbool hit = false;
\tint i;

\trcu_read_lock();
\tset = rcu_dereference(ph_active_set);
\tif (set) {
\t\tfor (i = 0; i < set->nrules; i++) {
\t\t\tif (strstr(path, set->rules[i])) {
\t\t\t\thit = true;
\t\t\t\tbreak;
\t\t\t}
\t\t}
\t}
\trcu_read_unlock();
\treturn hit;
}"""

    if old_match not in src:
        raise SystemExit("ERROR: Expected ph_match_str() block not found in fs/pathhide.c")
    src = src.replace(old_match, new_match, 1)

    old_writers = """static int ph_add_locked(const char *s)
{
\tint i;

\tif (!ph_rule_sane(s))
\t\treturn -EINVAL;

\tfor (i = 0; i < ph_nrules; i++)
\t\tif (!strcmp(ph_rules[i], s))
\t\t\treturn 0;
\tif (ph_nrules >= PH_MAX_RULES)
\t\treturn -ENOSPC;
\tstrscpy(ph_rules[ph_nrules], s, PH_RULE_LEN);
\tif (!ph_rules[ph_nrules][0])
\t\treturn -EINVAL;
\tWRITE_ONCE(ph_nrules, ph_nrules + 1);
\treturn 0;
}

static int ph_del_locked(const char *s)
{
\tint i, n = ph_nrules;

\tfor (i = 0; i < n; i++) {
\t\tif (!strcmp(ph_rules[i], s)) {
\t\t\tmemmove(&ph_rules[i], &ph_rules[i + 1],
\t\t\t\t(n - i - 1) * PH_RULE_LEN);
\t\t\tWRITE_ONCE(ph_nrules, n - 1);
\t\t\treturn 0;
\t\t}
\t}
\treturn -ENOENT;
}

int pathhide_ctl(const char *buf, size_t count)
{
\tchar line[PH_RULE_LEN + 1];
\tunsigned long flags;
\tconst char *s;
\tsize_t n = count;
\tint ret;

\tif (n == 0)
\t\treturn -EINVAL;
\tif (n > PH_RULE_LEN)
\t\treturn -ENAMETOOLONG;
\tmemcpy(line, buf, n);
\tline[n] = '\\0';
\twhile (n && (line[n - 1] == '\\n' || line[n - 1] == '\\r'))
\t\tline[--n] = '\\0';
\tif (n == 0)
\t\treturn 0;

\tif (line[0] == '-' && line[1] == '\\0') {
\t\tspin_lock_irqsave(&ph_lock, flags);
\t\tWRITE_ONCE(ph_nrules, 0);
\t\tspin_unlock_irqrestore(&ph_lock, flags);
\t\treturn 0;
\t}

\tif (line[0] == '~' || line[0] == '+')
\t\ts = line + 1;
\telse
\t\ts = line;
\tif (!*s)
\t\treturn -EINVAL;
\tif (strlen(s) >= PH_RULE_LEN)
\t\treturn -ENAMETOOLONG;

\tspin_lock_irqsave(&ph_lock, flags);
\tif (line[0] == '~')
\t\tret = ph_del_locked(s);
\telse
\t\tret = ph_add_locked(s);
\tspin_unlock_irqrestore(&ph_lock, flags);
\treturn ret;
}

int pathhide_get_rule(int idx, char *out, size_t outsz)
{
\tunsigned long flags;
\tint len = 0;

\tif (!out || outsz < PH_RULE_LEN || idx < 0)
\t\treturn -EINVAL;
\tspin_lock_irqsave(&ph_lock, flags);
\tif (idx < ph_nrules) {
\t\tstrscpy(out, ph_rules[idx], outsz);
\t\tlen = strlen(out);
\t}
\tspin_unlock_irqrestore(&ph_lock, flags);
\treturn len;
}"""

    new_writers = """static int ph_add_locked(const char *s)
{
\tstruct ph_rule_set *old, *next;
\tint i, n;

\tif (!ph_rule_sane(s))
\t\treturn -EINVAL;

\told = rcu_dereference_protected(ph_active_set, lockdep_is_held(&ph_mutex));
\tn = old ? old->nrules : 0;
\tfor (i = 0; i < n; i++)
\t\tif (!strcmp(old->rules[i], s))
\t\t\treturn 0;
\tif (n >= PH_MAX_RULES)
\t\treturn -ENOSPC;

\tnext = kzalloc(sizeof(*next), GFP_KERNEL);
\tif (!next)
\t\treturn -ENOMEM;
\tif (old && n > 0)
\t\tmemcpy(next->rules, old->rules, (size_t)n * PH_RULE_LEN);
\tstrscpy(next->rules[n], s, PH_RULE_LEN);
\tif (!next->rules[n][0]) {
\t\tkfree(next);
\t\treturn -EINVAL;
\t}
\tnext->nrules = n + 1;
\trcu_assign_pointer(ph_active_set, next);
\tWRITE_ONCE(ph_nrules, next->nrules);
\tif (old)
\t\tkfree_rcu(old, rcu);
\treturn 0;
}

static int ph_del_locked(const char *s)
{
\tstruct ph_rule_set *old, *next;
\tint i, n;

\told = rcu_dereference_protected(ph_active_set, lockdep_is_held(&ph_mutex));
\tif (!old || old->nrules <= 0)
\t\treturn -ENOENT;
\tn = old->nrules;
\tfor (i = 0; i < n; i++) {
\t\tif (!strcmp(old->rules[i], s)) {
\t\t\tnext = kzalloc(sizeof(*next), GFP_KERNEL);
\t\t\tif (!next)
\t\t\t\treturn -ENOMEM;
\t\t\tif (i > 0)
\t\t\t\tmemcpy(next->rules, old->rules, (size_t)i * PH_RULE_LEN);
\t\t\tif (i + 1 < n)
\t\t\t\tmemcpy(&next->rules[i], &old->rules[i + 1],
\t\t\t\t       (size_t)(n - i - 1) * PH_RULE_LEN);
\t\t\tnext->nrules = n - 1;
\t\t\trcu_assign_pointer(ph_active_set, next);
\t\t\tWRITE_ONCE(ph_nrules, next->nrules);
\t\t\tkfree_rcu(old, rcu);
\t\t\treturn 0;
\t\t}
\t}
\treturn -ENOENT;
}

int pathhide_ctl(const char *buf, size_t count)
{
\tchar line[PH_RULE_LEN + 1];
\tconst char *s;
\tsize_t n = count;
\tint ret;

\tif (n == 0)
\t\treturn -EINVAL;
\tif (n > PH_RULE_LEN)
\t\treturn -ENAMETOOLONG;
\tmemcpy(line, buf, n);
\tline[n] = '\\0';
\twhile (n && (line[n - 1] == '\\n' || line[n - 1] == '\\r'))
\t\tline[--n] = '\\0';
\tif (n == 0)
\t\treturn 0;

\tif (line[0] == '-' && line[1] == '\\0') {
\t\tstruct ph_rule_set *old;

\t\tmutex_lock(&ph_mutex);
\t\told = rcu_dereference_protected(ph_active_set, lockdep_is_held(&ph_mutex));
\t\trcu_assign_pointer(ph_active_set, NULL);
\t\tWRITE_ONCE(ph_nrules, 0);
\t\tmutex_unlock(&ph_mutex);
\t\tif (old)
\t\t\tkfree_rcu(old, rcu);
\t\treturn 0;
\t}

\tif (line[0] == '~' || line[0] == '+')
\t\ts = line + 1;
\telse
\t\ts = line;
\tif (!*s)
\t\treturn -EINVAL;
\tif (strlen(s) >= PH_RULE_LEN)
\t\treturn -ENAMETOOLONG;

\tmutex_lock(&ph_mutex);
\tif (line[0] == '~')
\t\tret = ph_del_locked(s);
\telse
\t\tret = ph_add_locked(s);
\tmutex_unlock(&ph_mutex);
\treturn ret;
}

int pathhide_get_rule(int idx, char *out, size_t outsz)
{
\tstruct ph_rule_set *set;
\tint len = 0;

\tif (!out || outsz < PH_RULE_LEN || idx < 0)
\t\treturn -EINVAL;
\trcu_read_lock();
\tset = rcu_dereference(ph_active_set);
\tif (set && idx < set->nrules) {
\t\tstrscpy(out, set->rules[idx], outsz);
\t\tlen = strlen(out);
\t}
\trcu_read_unlock();
\treturn len;
}"""

    if old_writers not in src:
        raise SystemExit("ERROR: Expected pathhide writer/getter block not found in fs/pathhide.c")
    src = src.replace(old_writers, new_writers, 1)

    old_seq = """static int ph_seq_show(struct seq_file *m, void *v)
{
\tunsigned long flags;
\tint i;

\tspin_lock_irqsave(&ph_lock, flags);
\tfor (i = 0; i < ph_nrules; i++)
\t\tseq_printf(m, "%s\\n", ph_rules[i]);
\tspin_unlock_irqrestore(&ph_lock, flags);
\treturn 0;
}"""

    new_seq = """static int ph_seq_show(struct seq_file *m, void *v)
{
\tstruct ph_rule_set *set;
\tint i;

\trcu_read_lock();
\tset = rcu_dereference(ph_active_set);
\tif (set) {
\t\tfor (i = 0; i < set->nrules; i++)
\t\t\tseq_printf(m, "%s\\n", set->rules[i]);
\t}
\trcu_read_unlock();
\treturn 0;
}"""

    if old_seq in src:
        src = src.replace(old_seq, new_seq, 1)

    with open(ph_c, "w", encoding="utf-8") as fh:
        fh.write(src)
    print("[+] Converted fs/pathhide.c from global IRQ-disabling spinlock to lockless RCU rule snapshots")


def patch_ghost_rcu(common_dir: str) -> None:
    gh_c = os.path.join(common_dir, "fs", "proc", "ghost.c")
    if not os.path.isfile(gh_c):
        print(f"[!] {gh_c} not found; skipping ghost.c RCU hardening")
        return

    src = open(gh_c, "r", encoding="utf-8").read()
    if "NX789J_AUDIT_GHOST_RCU" in src:
        print("[*] fs/proc/ghost.c RCU hardening already applied")
        return

    old_decl = """static u32 ghost_uids[GH_MAX_UIDS];
static int ghost_nuids;
static u32 ghost_cuids[GH_MAX_UIDS];
static int ghost_ncuids;"""

    new_decl = """/* NX789J_AUDIT_GHOST_RCU */
struct gh_uid_set {
\tstruct rcu_head rcu;
\tint count;
\tu32 uids[GH_MAX_UIDS];
};

static struct gh_uid_set __rcu *ghost_uid_set;
static int ghost_nuids;
static struct gh_uid_set __rcu *ghost_cuid_set;
static int ghost_ncuids;"""

    if old_decl not in src:
        raise SystemExit("ERROR: Expected ghost UID table declarations not found in fs/proc/ghost.c")
    src = src.replace(old_decl, new_decl, 1)

    old_readers = """static bool ghost_uid_in_table(u32 uid)
{
\tint i, n = smp_load_acquire(&ghost_nuids);
\tu32 appid = ghost_appid(uid);

\tif (n > GH_MAX_UIDS)
\t\tn = GH_MAX_UIDS;
\tfor (i = 0; i < n; i++) {
\t\tu32 e = READ_ONCE(ghost_uids[i]);

\t\tif (e == uid || e == appid)
\t\t\treturn true;
\t}
\treturn false;
}

/* The uids userspace asked us to conceal from the callers in ghost_uids[].
 * Separate from that table on purpose: one says "this caller must not see",
 * the other says "this is what it must not see". A single list cannot express
 * the pair, and folding them would conceal the detectors from each other.
 */
bool ghost_uid_concealed(u32 uid)
{
\tint i, n = smp_load_acquire(&ghost_ncuids);
\tu32 appid = ghost_appid(uid);
\tbool hit = false;

\t/* Same clamp as ghost_uid_in_table(). The count is only ever raised under
\t * ghost_mutex behind a bound check, so this cannot fire -- it is here so
\t * that a torn or future-miscounted read walks the array and not past it.
\t */
\tif (n > GH_MAX_UIDS)
\t\tn = GH_MAX_UIDS;
\t/* No early return: a uid's slot in the table must not show in the time. */
\tfor (i = 0; i < n; i++) {
\t\tu32 e = READ_ONCE(ghost_cuids[i]);

\t\thit |= (e == uid) | (e == appid);
\t}
\treturn hit;
}"""

    new_readers = """static bool ghost_uid_in_table(u32 uid)
{
\tstruct gh_uid_set *set;
\tu32 appid = ghost_appid(uid);
\tbool hit = false;
\tint i;

\trcu_read_lock();
\tset = rcu_dereference(ghost_uid_set);
\tif (set) {
\t\tint n = min(set->count, GH_MAX_UIDS);

\t\tfor (i = 0; i < n; i++) {
\t\t\tu32 e = set->uids[i];

\t\t\tif (e == uid || e == appid) {
\t\t\t\thit = true;
\t\t\t\tbreak;
\t\t\t}
\t\t}
\t}
\trcu_read_unlock();
\treturn hit;
}

bool ghost_uid_concealed(u32 uid)
{
\tstruct gh_uid_set *set;
\tu32 appid = ghost_appid(uid);
\tbool hit = false;
\tint i;

\trcu_read_lock();
\tset = rcu_dereference(ghost_cuid_set);
\tif (set) {
\t\tint n = min(set->count, GH_MAX_UIDS);

\t\t/* No early return: keep lookup time independent of slot index. */
\t\tfor (i = 0; i < n; i++) {
\t\t\tu32 e = set->uids[i];

\t\t\thit |= (e == uid) | (e == appid);
\t\t}
\t}
\trcu_read_unlock();
\treturn hit;
}"""

    if old_readers not in src:
        raise SystemExit("ERROR: Expected ghost UID reader functions not found in fs/proc/ghost.c")
    src = src.replace(old_readers, new_readers, 1)

    # Fast-path early return in ghost_hidden_path() before d_path()
    old_hp = """\tif (!nm_uid_blocked && !READ_ONCE(ghost_nuids))
\t\treturn false;
\tif (!path || !path->dentry || !path->mnt)
\t\treturn false;"""
    new_hp = """\tif (!READ_ONCE(ghost_nrules))
\t\treturn false;
\tif (!nm_uid_blocked && !READ_ONCE(ghost_nuids))
\t\treturn false;
\tif (!path || !path->dentry || !path->mnt)
\t\treturn false;"""
    if old_hp not in src:
        raise SystemExit("ERROR: Expected ghost_hidden_path() fast-path anchor not found in fs/proc/ghost.c")
    src = src.replace(old_hp, new_hp, 1)

    old_uid_ops = """static int ghost_add_cuid_locked(u32 uid)
{
\tif (ghost_uid_concealed(uid))
\t\treturn 0;
\tif (ghost_ncuids >= GH_MAX_UIDS)
\t\treturn -ENOSPC;
\tWRITE_ONCE(ghost_cuids[ghost_ncuids], uid);
\tsmp_wmb();
\tWRITE_ONCE(ghost_ncuids, ghost_ncuids + 1);
\treturn 0;
}

static int ghost_del_cuid_locked(u32 uid)
{
\tint i, n = ghost_ncuids;

\tfor (i = 0; i < n; i++) {
\t\tif (ghost_cuids[i] == uid) {
\t\t\tWRITE_ONCE(ghost_cuids[i], ghost_cuids[n - 1]);
\t\t\tsmp_wmb();
\t\t\tWRITE_ONCE(ghost_ncuids, n - 1);
\t\t\treturn 0;
\t\t}
\t}
\treturn -ENOENT;
}

static int ghost_add_uid_locked(u32 uid)
{
\tif (ghost_uid_in_table(uid))
\t\treturn 0;
\tif (ghost_nuids >= GH_MAX_UIDS)
\t\treturn -ENOSPC;
\tWRITE_ONCE(ghost_uids[ghost_nuids], uid);
\tsmp_wmb();
\tWRITE_ONCE(ghost_nuids, ghost_nuids + 1);
\treturn 0;
}

static int ghost_del_uid_locked(u32 uid)
{
\tint i, n = ghost_nuids;

\tfor (i = 0; i < n; i++) {
\t\tif (ghost_uids[i] == uid) {
\t\t\tWRITE_ONCE(ghost_uids[i], ghost_uids[n - 1]);
\t\t\tsmp_wmb();
\t\t\tWRITE_ONCE(ghost_nuids, n - 1);
\t\t\treturn 0;
\t\t}
\t}
\treturn -ENOENT;
}"""

    new_uid_ops = """static void ghost_clear_uidset_locked(struct gh_uid_set __rcu **slot, int *countp)
{
\tstruct gh_uid_set *old;

\told = rcu_dereference_protected(*slot, lockdep_is_held(&ghost_mutex));
\trcu_assign_pointer(*slot, NULL);
\tWRITE_ONCE(*countp, 0);
\tif (old)
\t\tkfree_rcu(old, rcu);
}

static int ghost_add_uidset_locked(struct gh_uid_set __rcu **slot, int *countp, u32 uid)
{
\tstruct gh_uid_set *old, *next;
\tu32 appid = ghost_appid(uid);
\tint i, n;

\told = rcu_dereference_protected(*slot, lockdep_is_held(&ghost_mutex));
\tn = old ? old->count : 0;
\tfor (i = 0; i < n; i++)
\t\tif (old->uids[i] == uid || old->uids[i] == appid)
\t\t\treturn 0;
\tif (n >= GH_MAX_UIDS)
\t\treturn -ENOSPC;

\tnext = kzalloc(sizeof(*next), GFP_KERNEL);
\tif (!next)
\t\treturn -ENOMEM;
\tif (old && n > 0)
\t\tmemcpy(next->uids, old->uids, (size_t)n * sizeof(u32));
\tnext->uids[n] = uid;
\tnext->count = n + 1;
\trcu_assign_pointer(*slot, next);
\tWRITE_ONCE(*countp, next->count);
\tif (old)
\t\tkfree_rcu(old, rcu);
\treturn 0;
}

static int ghost_del_uidset_locked(struct gh_uid_set __rcu **slot, int *countp, u32 uid)
{
\tstruct gh_uid_set *old, *next;
\tint i, n;

\told = rcu_dereference_protected(*slot, lockdep_is_held(&ghost_mutex));
\tif (!old || old->count <= 0)
\t\treturn -ENOENT;
\tn = old->count;
\tfor (i = 0; i < n; i++) {
\t\tif (old->uids[i] == uid) {
\t\t\tnext = kzalloc(sizeof(*next), GFP_KERNEL);
\t\t\tif (!next)
\t\t\t\treturn -ENOMEM;
\t\t\tif (i > 0)
\t\t\t\tmemcpy(next->uids, old->uids, (size_t)i * sizeof(u32));
\t\t\tif (i + 1 < n)
\t\t\t\tmemcpy(&next->uids[i], &old->uids[i + 1],
\t\t\t\t       (size_t)(n - i - 1) * sizeof(u32));
\t\t\tnext->count = n - 1;
\t\t\trcu_assign_pointer(*slot, next);
\t\t\tWRITE_ONCE(*countp, next->count);
\t\t\tkfree_rcu(old, rcu);
\t\t\treturn 0;
\t\t}
\t}
\treturn -ENOENT;
}

static int ghost_add_cuid_locked(u32 uid)
{
\treturn ghost_add_uidset_locked(&ghost_cuid_set, &ghost_ncuids, uid);
}

static int ghost_del_cuid_locked(u32 uid)
{
\treturn ghost_del_uidset_locked(&ghost_cuid_set, &ghost_ncuids, uid);
}

static int ghost_add_uid_locked(u32 uid)
{
\treturn ghost_add_uidset_locked(&ghost_uid_set, &ghost_nuids, uid);
}

static int ghost_del_uid_locked(u32 uid)
{
\treturn ghost_del_uidset_locked(&ghost_uid_set, &ghost_nuids, uid);
}"""

    if old_uid_ops not in src:
        raise SystemExit("ERROR: Expected ghost add/del UID functions not found in fs/proc/ghost.c")
    src = src.replace(old_uid_ops, new_uid_ops, 1)

    old_clear = """\t\telse if (op == 'c')
\t\t\tWRITE_ONCE(ghost_ncuids, 0);
\t\telse
\t\t\tWRITE_ONCE(ghost_nuids, 0);"""
    new_clear = """\t\telse if (op == 'c')
\t\t\tghost_clear_uidset_locked(&ghost_cuid_set, &ghost_ncuids);
\t\telse
\t\t\tghost_clear_uidset_locked(&ghost_uid_set, &ghost_nuids);"""
    if old_clear not in src:
        raise SystemExit("ERROR: Expected ghost_ctl clear block not found in fs/proc/ghost.c")
    src = src.replace(old_clear, new_clear, 1)

    # Atomic fail-closed replace for op == 'u' / 'c' (no zero-before-populate window)
    old_replace = """\tif (replace) {
\t\tif (op == 'c')
\t\t\tWRITE_ONCE(ghost_ncuids, 0);
\t\telse
\t\t\tWRITE_ONCE(ghost_nuids, 0);
\t}"""
    new_replace = """\tif (replace) {
\t\tstruct gh_uid_set *staged_set, *old_set;
\t\tstruct gh_uid_set __rcu **slot = (op == 'c') ? &ghost_cuid_set : &ghost_uid_set;
\t\tint *countp = (op == 'c') ? &ghost_ncuids : &ghost_nuids;
\t\tint i;

\t\tstaged_set = kzalloc(sizeof(*staged_set), GFP_KERNEL);
\t\tif (!staged_set) {
\t\t\tmutex_unlock(&ghost_mutex);
\t\t\treturn -ENOMEM;
\t\t}
\t\twhile ((len = ghost_next_token(&p, end, line)) != 0) {
\t\t\tbool dup = false;
\t\t\tu32 appid;

\t\t\tif (len < 0) {
\t\t\t\tif (!first_err)
\t\t\t\t\tfirst_err = len;
\t\t\t\tcontinue;
\t\t\t}
\t\t\tif (kstrtou32(line, 10, &uid) || uid == 0) {
\t\t\t\tif (!first_err)
\t\t\t\t\tfirst_err = -EINVAL;
\t\t\t\tcontinue;
\t\t\t}
\t\t\tappid = ghost_appid(uid);
\t\t\tfor (i = 0; i < staged_set->count; i++) {
\t\t\t\tif (staged_set->uids[i] == uid || staged_set->uids[i] == appid) {
\t\t\t\t\tdup = true;
\t\t\t\t\tbreak;
\t\t\t\t}
\t\t\t}
\t\t\tif (!dup) {
\t\t\t\tif (staged_set->count >= GH_MAX_UIDS) {
\t\t\t\t\tif (!first_err)
\t\t\t\t\t\tfirst_err = -ENOSPC;
\t\t\t\t} else {
\t\t\t\t\tstaged_set->uids[staged_set->count++] = uid;
\t\t\t\t}
\t\t\t}
\t\t\tntok++;
\t\t}
\t\tif (staged_set->count == 0) {
\t\t\tkfree(staged_set);
\t\t\tmutex_unlock(&ghost_mutex);
\t\t\treturn first_err ? first_err : -EINVAL;
\t\t}
\t\told_set = rcu_dereference_protected(*slot, lockdep_is_held(&ghost_mutex));
\t\trcu_assign_pointer(*slot, staged_set);
\t\tWRITE_ONCE(*countp, staged_set->count);
\t\tmutex_unlock(&ghost_mutex);
\t\tif (old_set)
\t\t\tkfree_rcu(old_set, rcu);
\t\treturn first_err;
\t}"""
    if old_replace not in src:
        raise SystemExit("ERROR: Expected ghost_ctl replace block not found in fs/proc/ghost.c")
    src = src.replace(old_replace, new_replace, 1)

    old_get = """\t} else {
\t\tidx -= ghost_nrules;
\t\tif (idx < ghost_nuids)
\t\t\tlen = scnprintf(out, outsz, "u %u", ghost_uids[idx]);
\t\telse if (idx - ghost_nuids < ghost_ncuids)
\t\t\tlen = scnprintf(out, outsz, "c %u",
\t\t\t\t\tghost_cuids[idx - ghost_nuids]);
\t}"""
    new_get = """\t} else {
\t\tstruct gh_uid_set *uset, *cset;
\t\tint nu, nc;

\t\tuset = rcu_dereference_protected(ghost_uid_set, lockdep_is_held(&ghost_mutex));
\t\tcset = rcu_dereference_protected(ghost_cuid_set, lockdep_is_held(&ghost_mutex));
\t\tnu = uset ? uset->count : 0;
\t\tnc = cset ? cset->count : 0;
\t\tidx -= ghost_nrules;
\t\tif (idx < nu)
\t\t\tlen = scnprintf(out, outsz, "u %u", uset->uids[idx]);
\t\telse if (idx - nu < nc)
\t\t\tlen = scnprintf(out, outsz, "c %u", cset->uids[idx - nu]);
\t}"""
    if old_get not in src:
        raise SystemExit("ERROR: Expected ghost_get_rule() UID block not found in fs/proc/ghost.c")
    src = src.replace(old_get, new_get, 1)

    with open(gh_c, "w", encoding="utf-8") as fh:
        fh.write(src)
    print("[+] Hardened fs/proc/ghost.c (RCU UID/CUID snapshots, atomic replace, zero-rule fast-path)")


def patch_nomount_stealth(common_dir: str) -> None:
    nm_h = os.path.join(common_dir, "fs", "nomount.h")
    if os.path.isfile(nm_h):
        src = open(nm_h, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_NOMOUNT_QUIET" not in src:
            old_log = """#ifdef NOMOUNT_DEBUG
#define nm_debug(fmt, ...) printk(KERN_DEBUG NM_LOG_TAG "[DEBUG] " fmt, ##__VA_ARGS__)
#define nm_info(fmt, ...)  printk(KERN_INFO NM_LOG_TAG fmt, ##__VA_ARGS__)
#else
#define nm_debug(fmt, ...) no_printk(NM_LOG_TAG "[DEBUG] " fmt, ##__VA_ARGS__)
#define nm_info(fmt, ...)  no_printk(NM_LOG_TAG fmt, ##__VA_ARGS__)
#endif
#define nm_warn(fmt, ...) printk(KERN_WARNING NM_LOG_TAG "[WARN] " fmt, ##__VA_ARGS__)
#define nm_err(fmt, ...)  printk(KERN_ERR NM_LOG_TAG "[ERROR] " fmt, ##__VA_ARGS__)
#define nm_warn_once(fmt, ...) printk_once(KERN_WARNING NM_LOG_TAG "[WARN] " fmt, ##__VA_ARGS__)"""

            new_log = """/* NX789J_AUDIT_NOMOUNT_QUIET */
#ifdef NOMOUNT_DEBUG
#define nm_debug(fmt, ...) printk(KERN_DEBUG NM_LOG_TAG "[DEBUG] " fmt, ##__VA_ARGS__)
#define nm_info(fmt, ...)  printk(KERN_INFO NM_LOG_TAG fmt, ##__VA_ARGS__)
#define nm_warn(fmt, ...)  printk(KERN_WARNING NM_LOG_TAG "[WARN] " fmt, ##__VA_ARGS__)
#define nm_err(fmt, ...)   printk(KERN_ERR NM_LOG_TAG "[ERROR] " fmt, ##__VA_ARGS__)
#define nm_warn_once(fmt, ...) printk_once(KERN_WARNING NM_LOG_TAG "[WARN] " fmt, ##__VA_ARGS__)
#else
#define nm_debug(fmt, ...) no_printk(NM_LOG_TAG "[DEBUG] " fmt, ##__VA_ARGS__)
#define nm_info(fmt, ...)  no_printk(NM_LOG_TAG fmt, ##__VA_ARGS__)
#define nm_warn(fmt, ...)  no_printk(NM_LOG_TAG "[WARN] " fmt, ##__VA_ARGS__)
#define nm_err(fmt, ...)   no_printk(NM_LOG_TAG "[ERROR] " fmt, ##__VA_ARGS__)
#define nm_warn_once(fmt, ...) no_printk(NM_LOG_TAG "[WARN] " fmt, ##__VA_ARGS__)
#endif"""
            if old_log not in src:
                raise SystemExit("ERROR: Expected NoMount logging macros not found in fs/nomount.h")
            src = src.replace(old_log, new_log, 1)
            with open(nm_h, "w", encoding="utf-8") as fh:
                fh.write(src)
            print("[+] Silenced release-build NoMount printk tags in fs/nomount.h")

    nl_c = os.path.join(common_dir, "net", "netlink", "af_netlink.c")
    if os.path.isfile(nl_c):
        src = open(nl_c, "r", encoding="utf-8").read()
        if "NX789J_AUDIT_HIDE_NOMOUNT_NL" not in src:
            fn_pos = src.find("static int netlink_native_seq_show(")
            if fn_pos == -1:
                fn_pos = src.find("static int netlink_seq_show(")
            if fn_pos != -1:
                anchor = "\t\tstruct sock *s = v;\n\t\tstruct netlink_sock *nlk = nlk_sk(s);"
                pos = src.find(anchor, fn_pos)
                if pos != -1:
                    guard = (
                        "\n#ifdef CONFIG_NOMOUNT\n"
                        "\t\t/* NX789J_AUDIT_HIDE_NOMOUNT_NL */\n"
                        "\t\tif (s->sk_protocol == 29 && !uid_eq(current_uid(), GLOBAL_ROOT_UID))\n"
                        "\t\t\treturn 0;\n"
                        "#endif"
                    )
                    src = src[: pos + len(anchor)] + guard + src[pos + len(anchor) :]
                    with open(nl_c, "w", encoding="utf-8") as fh:
                        fh.write(src)
                    print("[+] Filtered NOMOUNT_NL_PROTO (29) from /proc/net/netlink for non-root callers")
                else:
                    print("[!] netlink_seq_show anchor not found in net/netlink/af_netlink.c; skipping")


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(f"Usage: {sys.argv[0]} <kernel_common_dir> <kernelsu_next_dir>")
    common_dir, ksun_dir = sys.argv[1], sys.argv[2]
    patch_susfs(common_dir)
    patch_susfs_vfs_hardening(common_dir)
    patch_ksun_supercall(ksun_dir)
    patch_ksun_app_profile(ksun_dir)
    patch_ksun_seccomp_preserve(ksun_dir)
    patch_ksun_suspend_and_selinux(ksun_dir)
    patch_selinux_dirty_edges(common_dir)
    patch_pathhide_rcu(common_dir)
    patch_ghost_rcu(common_dir)
    patch_nomount_stealth(common_dir)


if __name__ == "__main__":
    main()
