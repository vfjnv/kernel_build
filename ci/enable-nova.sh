#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$REPO_ROOT/work/kernel"
ROOT="$(cd "$ROOT" && pwd)"
SCRIPT="$ROOT/build_n0kernel.sh"
NOVA_ROOT="$ROOT/SukiSU-Nova-main"
echo "[Nova] root=$ROOT"
pwd
ls -la "$ROOT"
git -C "$ROOT" status --short --branch 2>&1 || echo "[Nova] source archive has no .git metadata"
test -f "$SCRIPT"
test -f "$NOVA_ROOT/kernel/Kconfig"
test -f "$NOVA_ROOT/kernel/Kbuild"

python3 - "$SCRIPT" "$NOVA_ROOT/kernel/core/init.c" "$NOVA_ROOT/kernel/Kconfig" <<'PY'
from pathlib import Path
import re, sys
script, init, nova_kconfig = map(Path, sys.argv[1:4])
s = script.read_text()
def rep(old, new, label):
    global s
    n = s.count(old)
    if n != 1:
        raise SystemExit(f"{label}: expected one exact match, got {n}")
    s = s.replace(old, new, 1)

rep("ROOT=$PWD\n", 'ROOT=$PWD\nNOVA_ROOT="$ROOT/SukiSU-Nova-main"\n', "Nova root")
rep("KSU=0; PACK_ONLY=0; LOCAL_AK3=0", "KSU=0; NOVA=0; PACK_ONLY=0; LOCAL_AK3=0", "option state")
rep("    --ksu)       KSU=1;;", "    --ksu)       KSU=1;;\n    --nova)      KSU=1; NOVA=1;;", "Nova option")
rep('OUT_SUFFIX=""\n[ "$KSU" = "1" ] && OUT_SUFFIX="_sukisu-ultra-v3.2.0"',
    'OUT_SUFFIX=""\nif [ "$NOVA" = "1" ]; then OUT_SUFFIX="_sukisu-nova"; elif [ "$KSU" = "1" ]; then OUT_SUFFIX="_sukisu-ultra-v3.2.0"; fi', "Nova suffix")
rep("apply_config_extras() {\n  scripts/config --file out/.config \\\n",
    'apply_config_extras() {\n  if [ "$NOVA" = "1" ]; then\n    scripts/config --file out/.config -e CONFIG_MODULES -e CONFIG_KPROBES -e CONFIG_EXT4_FS\n  else\n    scripts/config --file out/.config -d CONFIG_KPROBES\n  fi\n  scripts/config --file out/.config \\\n', "KPROBES mode switch")
old_switch = r'''apply_ksu_switch() {
  if [ "$KSU" = "1" ]; then
    scripts/config --file out/.config \
      -e KSU \
      -e KSU_SUSFS \
      -e KSU_SUSFS_SUS_OVERLAYFS \
      -e CONFIG_KSU_SUSFS_SUS_SU \
      -d CONFIG_KPM
  else
    scripts/config --file out/.config -d KSU
  fi
}'''
new_switch = r'''apply_ksu_switch() {
  if [ "$NOVA" = "1" ]; then
    scripts/config --file out/.config \
      -e CONFIG_MODULES \
      -e CONFIG_KPROBES \
      -e CONFIG_EXT4_FS \
      -e CONFIG_KSU \
      -e CONFIG_KALLSYMS \
      -d CONFIG_KPM
  elif [ "$KSU" = "1" ]; then
    scripts/config --file out/.config \
      -e KSU \
      -e KSU_SUSFS \
      -e KSU_SUSFS_SUS_OVERLAYFS \
      -e CONFIG_KSU_SUSFS_SUS_SU \
      -d CONFIG_KPM
  else
    scripts/config --file out/.config -d KSU
  fi
}'''
rep(old_switch, new_switch, "Nova config switch")

nova = r'''setup_nova() {
  echo "[Nova] Integrating supplied Nova source"
  test -f "$NOVA_ROOT/kernel/Kconfig"
  test -f "$NOVA_ROOT/kernel/Kbuild"
  if [ -L "$ROOT/drivers/kernelsu" ]; then
    rm -f "$ROOT/drivers/kernelsu"
  elif [ -f "$ROOT/drivers/kernelsu" ] && [ "$(cat "$ROOT/drivers/kernelsu")" = "../KernelSU/kernel" ]; then
    rm -f "$ROOT/drivers/kernelsu"
  elif [ -e "$ROOT/drivers/kernelsu" ]; then
    echo "[Nova] unexpected drivers/kernelsu entry"; exit 1
  fi
  ln -sfn "$NOVA_ROOT/kernel" "$ROOT/drivers/kernelsu"
  grep -Fq 'source "drivers/kernelsu/Kconfig"' "$ROOT/drivers/Kconfig" || \
    sed -i '/^endmenu$/i source "drivers/kernelsu/Kconfig"' "$ROOT/drivers/Kconfig"
  grep -Fq 'obj-$(CONFIG_KSU) += kernelsu/' "$ROOT/drivers/Makefile" || \
    printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$ROOT/drivers/Makefile"
  grep -Fq 'source "drivers/kernelsu/Kconfig"' "$ROOT/drivers/Kconfig"
  grep -Fq 'obj-$(CONFIG_KSU) += kernelsu/' "$ROOT/drivers/Makefile"
}
cleanup_nova() {
  sed -i '/^source "drivers\/kernelsu\/Kconfig"$/d' "$ROOT/drivers/Kconfig" 2>/dev/null || true
  if [ -L "$ROOT/drivers/kernelsu" ] && [ "$(readlink -f "$ROOT/drivers/kernelsu")" = "$(readlink -f "$NOVA_ROOT/kernel")" ]; then
    rm -f "$ROOT/drivers/kernelsu"
  fi
  ln -sfn ../KernelSU/kernel "$ROOT/drivers/kernelsu"
}

'''
needle = "apply_ksu_switch() {"
if s.count(needle) != 1:
    raise SystemExit("Nova setup insertion anchor mismatch")
s = s.replace(needle, nova + needle, 1)

rep('''if [ "$KSU" = "1" ] && [ "$PACK_ONLY" != "1" ]; then
  setup_ksu
  trap cleanup_ksu EXIT
fi''',
'''if [ "$KSU" = "1" ] && [ "$PACK_ONLY" != "1" ]; then
  if [ "$NOVA" = "1" ]; then
    setup_nova
    trap cleanup_nova EXIT
  else
    setup_ksu
    trap cleanup_ksu EXIT
  fi
fi''', "Nova dispatch")
rep("  make $MAKE_ARGS olddefconfig\n  verify_memopt_config",
'''  make $MAKE_ARGS olddefconfig
  if [ "$NOVA" = "1" ]; then
    echo "[Nova] Force final Kconfig prerequisites after first olddefconfig"
    ./scripts/config --file out/.config --enable MODULES --enable KPROBES --enable EXT4_FS --enable KALLSYMS --enable KALLSYMS_ALL --disable KPM
    make $MAKE_ARGS olddefconfig
    echo "[Nova] Final required config:"
    grep -E "^(CONFIG_(MODULES|KPROBES|EXT4_FS|KSU|KALLSYMS|KALLSYMS_ALL)=y|# CONFIG_KPM is not set)$" out/.config
    grep -qx "CONFIG_MODULES=y" out/.config || { echo "[Nova] CONFIG_MODULES is not y"; exit 1; }
    grep -qx "CONFIG_KPROBES=y" out/.config || { echo "[Nova] CONFIG_KPROBES is not y"; exit 1; }
    grep -qx "CONFIG_EXT4_FS=y" out/.config || { echo "[Nova] CONFIG_EXT4_FS is not y"; exit 1; }
    grep -qx "CONFIG_KSU=y" out/.config || { echo "[Nova] CONFIG_KSU is not y"; exit 1; }
    grep -qx "CONFIG_KALLSYMS=y" out/.config || { echo "[Nova] CONFIG_KALLSYMS is not y"; exit 1; }
    grep -qx "CONFIG_KALLSYMS_ALL=y" out/.config || { echo "[Nova] CONFIG_KALLSYMS_ALL is not y"; exit 1; }
    grep -qx "# CONFIG_KPM is not set" out/.config || { echo "[Nova] CONFIG_KPM unexpectedly enabled"; exit 1; }
  fi
  verify_memopt_config
''' , "post-olddefconfig final force and verification")
script.write_text(s)

# Nova KPM defaults to y upstream; make the safe non-KPM build the explicit default.
k = nova_kconfig.read_text()
pattern_kpm = r'(?ms)(^config KPM\n.*?^\s*default )y(\s*$)'
k2, count = re.subn(pattern_kpm, r'\1n\2', k)
if count != 1:
    raise SystemExit(f"Nova KPM default: expected one block, got {count}")
nova_kconfig.write_text(k2)

src = init.read_text()
pattern = r'(?m)^#if LINUX_VERSION_CODE >= KERNEL_VERSION\(6, 13, 0\)\nMODULE_IMPORT_NS.*?^#endif\n?$'
m = re.search(pattern, src, re.S)
if m:
    block = m.group(0)
    src = src[:m.start()] + '#ifdef MODULE_IMPORT_NS\n' + block + '#endif /* MODULE_IMPORT_NS */\n' + src[m.end():]
elif '#ifdef MODULE_IMPORT_NS\n' not in src:
    raise SystemExit("Nova MODULE_IMPORT_NS block not found")
init.write_text(src)
PY

bash -n "$SCRIPT"
echo "[Nova] helper and patched build script syntax verified"
 out/.config
    grep -qx "CONFIG_MODULES=y" out/.config || { echo "[Nova] CONFIG_MODULES is not y"; exit 1; }
    grep -qx "CONFIG_KPROBES=y" out/.config || { echo "[Nova] CONFIG_KPROBES is not y"; exit 1; }
    grep -qx "CONFIG_EXT4_FS=y" out/.config || { echo "[Nova] CONFIG_EXT4_FS is not y"; exit 1; }
    grep -qx "CONFIG_KSU=y" out/.config || { echo "[Nova] CONFIG_KSU is not y"; exit 1; }
    grep -qx "CONFIG_KALLSYMS=y" out/.config || { echo "[Nova] CONFIG_KALLSYMS is not y"; exit 1; }
    grep -qx "CONFIG_KALLSYMS_ALL=y" out/.config || { echo "[Nova] CONFIG_KALLSYMS_ALL is not y"; exit 1; }
    grep -qx "# CONFIG_KPM is not set" out/.config || { echo "[Nova] CONFIG_KPM unexpectedly enabled"; exit 1; }
  fi
  verify_memopt_config''', "post-olddefconfig checks")
script.write_text(s)

# Nova KPM defaults to y upstream; make the safe non-KPM build the explicit default.
k = nova_kconfig.read_text()
pattern_kpm = r'(?ms)(^config KPM\n.*?^\s*default )y(\s*$)'
k2, count = re.subn(pattern_kpm, r'\1n\2', k)
if count != 1:
    raise SystemExit(f"Nova KPM default: expected one block, got {count}")
nova_kconfig.write_text(k2)

src = init.read_text()
pattern = r'(?m)^#if LINUX_VERSION_CODE >= KERNEL_VERSION\(6, 13, 0\)\nMODULE_IMPORT_NS.*?^#endif\n?$'
m = re.search(pattern, src, re.S)
if m:
    block = m.group(0)
    src = src[:m.start()] + '#ifdef MODULE_IMPORT_NS\n' + block + '#endif /* MODULE_IMPORT_NS */\n' + src[m.end():]
elif '#ifdef MODULE_IMPORT_NS\n' not in src:
    raise SystemExit("Nova MODULE_IMPORT_NS block not found")
init.write_text(src)
PY

bash -n "$SCRIPT"
echo "[Nova] helper and patched build script syntax verified"
