#!/usr/bin/env python3
"""Equalise /proc/self/attr/current timing for pershoot/KernelSU-Next + SUSFS v2.4.0 (6.6).

Upstream Bouteillepleine/kernel_patches' equalise_setprocattr_timing_live.patch
targets upstream KernelSU's security_context_to_sid_with_policy() call in
selinux_hide.c, whereas pershoot/KernelSU-Next (dev-susfs) names the internal
8-argument helper __security_context_to_sid_with_policy().

Additionally, SUSFS v2.4.0 on android15-6.6 adds a kernel-side twin
susfs_selinux_setprocattr() in security/selinux/hooks.c whose cheap `else` arm
(empty / newline-prefixed payload) benefits from the same probe loop that
equalise_setprocattr_timing_susfs.patch applies to 6.12's
susfs_selinux_lsm_setattr().

Idempotent. Usage: equalise_setprocattr_pershoot.py <ksu_dir> <common_dir>
"""

import os
import sys


def patch_ksu_selinux_hide(ksu_dir: str) -> None:
    target = os.path.join(ksu_dir, "kernel", "feature", "selinux_hide.c")
    if not os.path.isfile(target):
        print(f"[*] {target} not found; skipping KSU setprocattr timing equalisation")
        return

    src = open(target, "r", encoding="utf-8").read()
    if "ksu_probe_ctx" in src:
        print(f"[*] {target} already has ksu_probe_ctx timing equalisation")
        return

    old_block = """        error = security_context_to_sid_live(value, size, &sid);
        if (error == -EAGAIN) {
            // stale type mark, use the dual parse
            error2 = __security_context_to_sid_with_policy(backup_sepolicy, value, size, &tmp_sid, SECSID_NULL,
                                                         GFP_KERNEL, &sid, &error);
            if (error2 || error)
                return error2 ?: error;
        } else if (error) {
            return error;
        }
    }

    new = prepare_creds();"""

    new_block = """        error = security_context_to_sid_live(value, size, &sid);
        if (error == -EAGAIN) {
            // stale type mark, use the dual parse
            error2 = __security_context_to_sid_with_policy(backup_sepolicy, value, size, &tmp_sid, SECSID_NULL,
                                                         GFP_KERNEL, &sid, &error);
            if (error2 || error) {
                static const char ksu_probe_ctx[] = "u:r:ksu:s0:c0,c1";
                u32 probe_sid = 0, probe_tmp_sid = 0;
                int probe_rc = 0, probe_i, probe_colons = 0;
                size_t probe_n;

                for (probe_n = 0; probe_n < size; probe_n++)
                    if (str[probe_n] == ':')
                        probe_colons++;
                if (probe_colons < 3 || !((str[0] >= 'a' && str[0] <= 'z') ||
                                          (str[0] >= 'A' && str[0] <= 'Z') ||
                                          (str[0] >= '0' && str[0] <= '9')))
                    for (probe_i = 0; backup_sepolicy && probe_i < 2; probe_i++)
                        __security_context_to_sid_with_policy(backup_sepolicy, ksu_probe_ctx,
                                                              sizeof(ksu_probe_ctx) - 1, &probe_tmp_sid, SECSID_NULL,
                                                              GFP_KERNEL, &probe_sid, &probe_rc);
                new = prepare_creds();
                if (new)
                    abort_creds(new);
                return error2 ?: error;
            }
        } else if (error) {
            return error;
        }
    } else {
        static const char ksu_probe_ctx[] = "u:r:ksu:s0:c0,c1";
        u32 probe_sid = 0, probe_tmp_sid = 0;
        int probe_rc = 0, probe_i;

        for (probe_i = 0; backup_sepolicy && probe_i < 2; probe_i++)
            __security_context_to_sid_with_policy(backup_sepolicy, ksu_probe_ctx, sizeof(ksu_probe_ctx) - 1,
                                                  &probe_tmp_sid, SECSID_NULL, GFP_KERNEL, &probe_sid, &probe_rc);
    }

    new = prepare_creds();"""

    old_block_guarded = old_block.replace(
        "if (error == -EAGAIN) {",
        "if (error == -EAGAIN && backup_sepolicy) {",
        1,
    )
    old_block_guarded_comment = old_block.replace(
        "        if (error == -EAGAIN) {",
        "        /* NX789J_AUDIT_SELINUX_HIDE_NULL_GUARD */\n        if (error == -EAGAIN && backup_sepolicy) {",
        1,
    )
    if old_block_guarded_comment in src:
        old_block = old_block_guarded_comment
        new_block = new_block.replace(
            "        if (error == -EAGAIN) {",
            "        /* NX789J_AUDIT_SELINUX_HIDE_NULL_GUARD */\n        if (error == -EAGAIN && backup_sepolicy) {",
            1,
        )
    elif old_block_guarded in src:
        old_block = old_block_guarded
        new_block = new_block.replace(
            "if (error == -EAGAIN) {",
            "if (error == -EAGAIN && backup_sepolicy) {",
            1,
        )
    if old_block not in src:
        raise SystemExit(
            f"ERROR: Expected my_setprocattr() dual-parse block not found in {target}"
        )

    src = src.replace(old_block, new_block, 1)
    with open(target, "w", encoding="utf-8") as fh:
        fh.write(src)
    print(f"[+] Applied setprocattr timing equalisation to {target}")


def patch_susfs_hooks_setprocattr(common_dir: str) -> None:
    target = os.path.join(common_dir, "security", "selinux", "hooks.c")
    if not os.path.isfile(target):
        raise SystemExit(f"ERROR: {target} not found")

    src = open(target, "r", encoding="utf-8").read()
    if "susfs_selinux_setprocattr" not in src:
        print(f"[*] susfs_selinux_setprocattr() not present in {target}; skipping")
        return

    fn_start = src.find("static int susfs_selinux_setprocattr(")
    if fn_start == -1:
        print(f"[*] susfs_selinux_setprocattr() definition not found in {target}; skipping")
        return

    fn_end = src.find("\n}\n", fn_start)
    if fn_end == -1:
        raise SystemExit(f"ERROR: Could not locate end of susfs_selinux_setprocattr() in {target}")

    fn_body = src[fn_start:fn_end]
    if "ksu_probe_ctx" in fn_body:
        print(f"[*] susfs_selinux_setprocattr() in {target} already has timing probe")
        return

    old_tail = """\t\tif (error)
\t\t\treturn error;
\t}

\tnew = prepare_creds();"""

    new_tail = """\t\tif (error) {
\t\t\tnew = prepare_creds();
\t\t\tif (new)
\t\t\t\tabort_creds(new);
\t\t\treturn error;
\t\t}
\t} else {
\t\tstatic const char ksu_probe_ctx[] = "u:r:ksu:s0:c0,c1";
\t\tu32 probe_sid;
\t\tint probe_i;

\t\tfor (probe_i = 0; probe_i < 2; probe_i++)
\t\t\tsusfs_security_context_to_sid(ksu_probe_ctx,
\t\t\t\t\t\tsizeof(ksu_probe_ctx) - 1,
\t\t\t\t\t\t&probe_sid, GFP_KERNEL);
\t}

\tnew = prepare_creds();"""

    if old_tail not in fn_body:
        raise SystemExit(
            f"ERROR: Expected parse tail not found inside susfs_selinux_setprocattr() in {target}"
        )

    patched_body = fn_body.replace(old_tail, new_tail, 1)
    src = src[:fn_start] + patched_body + src[fn_end:]
    with open(target, "w", encoding="utf-8") as fh:
        fh.write(src)
    print(f"[+] Applied setprocattr timing equalisation to susfs_selinux_setprocattr() in {target}")


def patch_selinux_inode_setxattr_poison(common_dir: str) -> None:
    """Replace early -EINVAL in selinux_inode_setxattr() with poison-input parsing
    so hidden contexts pay the exact same security_context_to_sid() cost as unknown types."""
    target = os.path.join(common_dir, "security", "selinux", "hooks.c")
    if not os.path.isfile(target):
        return
    src = open(target, "r", encoding="utf-8").read()
    if "NX789J_AUDIT_SETXATTR_POISON" in src:
        print(f"[*] selinux_inode_setxattr() poison-input already applied in {target}")
        return

    old_block = """\tif (__kuid_val(current_uid()) >= 2000 && size && value) {
\t\tsize_t hidden_len = strnlen(value, size);

\t\tif (strnstr(value, ":ksu:", hidden_len) ||
\t\t    strnstr(value, ":ksu_file:", hidden_len) ||
\t\t    strnstr(value, ":lsposed_file:", hidden_len) ||
\t\t    strnstr(value, ":zygisk_file:", hidden_len))
\t\t\treturn -EINVAL;
\t}

\trc = security_context_to_sid(value, size, &newsid,
\t\t\t\t     GFP_KERNEL);"""

    new_block = """\t/* NX789J_AUDIT_SETXATTR_POISON */
\tif (__kuid_val(current_uid()) >= 2000 && size && value) {
\t\tsize_t hidden_len = strnlen(value, size);
\t\tconst char *hit;

\t\thit = strnstr(value, ":ksu:", hidden_len);
\t\tif (!hit)
\t\t\thit = strnstr(value, ":ksu_file:", hidden_len);
\t\tif (!hit)
\t\t\thit = strnstr(value, ":lsposed_file:", hidden_len);
\t\tif (!hit)
\t\t\thit = strnstr(value, ":zygisk_file:", hidden_len);
\t\tif (hit) {
\t\t\tchar *poisoned = kmemdup(value, size, GFP_KERNEL);

\t\t\tif (poisoned) {
\t\t\t\tsize_t off = (size_t)(hit - (const char *)value);

\t\t\t\tif (off + 1 < size)
\t\t\t\t\tpoisoned[off + 1] = 'z';
\t\t\t\trc = security_context_to_sid(poisoned, size, &newsid, GFP_KERNEL);
\t\t\t\tkfree(poisoned);
\t\t\t}
\t\t\treturn -EINVAL;
\t\t}
\t}

\trc = security_context_to_sid(value, size, &newsid,
\t\t\t\t     GFP_KERNEL);"""

    if old_block not in src:
        print(f"[*] selinux_inode_setxattr() _hook early-return block not present in {target} (expected without _hook); skipping")
        return
    src = src.replace(old_block, new_block, 1)
    with open(target, "w", encoding="utf-8") as fh:
        fh.write(src)
    print(f"[+] Replaced early -EINVAL with poison-input parsing in selinux_inode_setxattr() ({target})")


def main() -> int:
    if len(sys.argv) != 3:
        sys.exit("usage: equalise_setprocattr_pershoot.py <ksu_dir> <common_dir>")
    patch_ksu_selinux_hide(sys.argv[1])
    patch_susfs_hooks_setprocattr(sys.argv[2])
    patch_selinux_inode_setxattr_poison(sys.argv[2])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
