# Third-Party Notices & Attributions

This repository integrates or fetches source code and tooling from the following open-source projects. All upstream copyright notices, license terms, and authorship are preserved.

## 1. Linux Kernel & Android Common Kernel (AOSP GKI `android15-6.6`)
- **Upstream:** https://android.googlesource.com/kernel/common
- **License:** GNU General Public License v2.0 (GPL-2.0-only)
- **Usage:** Synced at build time via Google `git-repo` from official AOSP GKI manifests (`common-android15-6.6-*`).

## 2. KernelSU-Next
- **Upstream:** https://github.com/KernelSU-Next/KernelSU-Next and https://github.com/pershoot/KernelSU-Next (`dev-susfs`)
- **License:** GNU General Public License v2.0 (GPL-2.0-only)
- **Usage:** Cloned at a pinned immutable commit during `scripts/build.sh` and compiled built-in as `drivers/kernelsu`.

## 3. SUSFS for KernelSU (`susfs4ksu`)
- **Upstream:** https://gitlab.com/simonpunk/susfs4ksu (`gki-android15-6.6`) and coexistence commits from https://gitlab.com/pershoot/susfs4ksu
- **License:** GNU General Public License v2.0 (GPL-2.0-only)
- **Usage:** Cloned at a pinned immutable commit during `scripts/build.sh` and patched cleanly into `common/fs/` and `common/include/linux/`.

## 4. AnyKernel3
- **Upstream:** https://github.com/osm0sis/AnyKernel3
- **Copyright:** Chris Renshaw (osm0sis) and contributors
- **License:** GNU General Public License v3.0 (`anykernel3/LICENSE`)
- **Usage:** Bundled core flashing framework (`anykernel3/tools/*`, `anykernel3/META-INF/*`) paired with an NX789J-specific `anykernel3/anykernel.sh`.

## 5. GKI Patch & Verification Utilities
- **Upstream Reference:** https://github.com/WildKernels/GKI_KernelSU_SUSFS
- **License:** GNU General Public License v2.0 / compatible open-source scripts
- **Usage:** Deterministic Kconfig fragment utilities (`append_fragment.py`, `verify_fragment.py`) and SUSFS `android15-6.6` context/compatibility helpers in `patches/`.

## 6. NoMount-Suite & Kernel Cloak Patches (`_hook`, `_pathhide`, `_ghost`)
- **Upstream:** https://github.com/Bouteillepleine/NoMount-Suite and https://github.com/Bouteillepleine/kernel_patches
- **License:** GNU General Public License v2.0 (GPL-2.0-only)
- **Usage:** Cloned at pinned immutable commits during `scripts/build.sh` to integrate the hookless Prism VFS engine (`fs/nomount.{c,h}`), `_pathhide` (`fs/pathhide.{c,h}`), `_ghost` (`fs/proc/ghost.{c,h}`), `_hook` SELinux hardening patches, and SUSFS v2.4.0 coexistence reconciliation tooling.
