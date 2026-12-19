#!/usr/bin/env bash
set -euo pipefail
ROOT="$KERNEL_ROOT"
SCRIPT="$ROOT/build_n0kernel.sh"
test -n "$ROOT"
test -f "$SCRIPT" || { echo "build_n0kernel.sh not found under $ROOT"; exit 1; }

python3 - "$SCRIPT" "$ROOT" <<'PYEDIT'
from pathlib import Path
import sys

script = Path(sys.argv[1])
root = Path(sys.argv[2])
s = script.read_text()

def replace_once(old, new, label):
    global s
    count = s.count(old)
    if count != 1:
        raise SystemExit(f"{label}: expected one match, got {count}")
    s = s.replace(old, new, 1)

replace_once("KSU=0; PACK_ONLY=0; LOCAL_AK3=0",
             "KSU=0; NOVA=0; PACK_ONLY=0; LOCAL_AK3=0", "option state")
replace_once("    --ksu)       KSU=1;;",
             "    --ksu)       KSU=1;;\n    --nova)      KSU=1; NOVA=1;;", "Nova option")
replace_once('OUT_SUFFIX=""\n[ "$KSU" = "1" ] && OUT_SUFFIX="_sukisu-ultra-v3.2.0"',
             'OUT_SUFFIX=""\nif [ "$NOVA" = "1" ]; then OUT_SUFFIX="_sukisu-nova"; elif [ "$KSU" = "1" ]; then OUT_SUFFIX="_sukisu-ultra-v3.2.0"; fi',
             "Nova output suffix")

replace_once("    -d CONFIG_KPROBES \\\\",
             "    -e CONFIG_KPROBES \\\\", "enable CONFIG_KPROBES")
kprobes_line = "    -e CONFIG_KPROBES \\\\"
if s.count(kprobes_line) != 1:
    raise SystemExit("CONFIG_KPROBES enable line missing or duplicated")
s = s.replace(kprobes_line, kprobes_line + "\n    -e CONFIG_EXT4_FS \\\\", 1)

old_switch = "\n".join([
"apply_ksu_switch() {",
'  if [ "$KSU" = "1" ]; then',
"    scripts/config --file out/.config \\",
"      -e KSU \\",
"      -e KSU_SUSFS \\",
"      -e KSU_SUSFS_SUS_OVERLAYFS \\",
"      -e CONFIG_KSU_SUSFS_SUS_SU \\",
"      -d CONFIG_KPM",
"  else",
"    scripts/config --file out/.config -d KSU",
"  fi",
"}"
])
new_switch = "\n".join([
"apply_ksu_switch() {",
'  if [ "$NOVA" = "1" ]; then',
"    scripts/config --file out/.config \\",
"      -e CONFIG_KPROBES \\",
"      -e CONFIG_EXT4_FS \\",
"      -e CONFIG_KSU \\",
"      -e CONFIG_KPM \\",
"      -e CONFIG_KALLSYMS \\",
"      -e CONFIG_KALLSYMS_ALL",
'  elif [ "$KSU" = "1" ]; then',
"    scripts/config --file out/.config \\",
"      -e KSU \\",
"      -e KSU_SUSFS \\",
"      -e KSU_SUSFS_SUS_OVERLAYFS \\",
"      -e CONFIG_KSU_SUSFS_SUS_SU \\",
"      -d CONFIG_KPM",
"  else",
"    scripts/config --file out/.config -d KSU",
"  fi",
"}"
])
replace_once(old_switch, new_switch, "Nova config switch")

setup_lines = [
"setup_nova() {",
'  echo "[Nova] Integrating SukiSU-Nova main"',
'  [ -f "$ROOT/SukiSU-Nova-main/kernel/Kconfig" ] || { echo "[Nova] missing SukiSU-Nova kernel/Kconfig"; exit 1; }',
'  ln -sfn ../SukiSU-Nova-main/kernel "$ROOT/drivers/kernelsu"',
'  grep -q \\'source "drivers/kernelsu/Kconfig"\\' "$ROOT/drivers/Kconfig" || sed -i \\'/endmenu/i source "drivers/kernelsu/Kconfig"\\' "$ROOT/drivers/Kconfig"',
'  grep -q \\'obj-$(CONFIG_KSU) += kernelsu/\\' "$ROOT/drivers/Makefile" || echo "obj-$(CONFIG_KSU) += kernelsu/" >> "$ROOT/drivers/Makefile"',
'  echo "[Nova] Kconfig and Kbuild entries installed"',
"}",
"cleanup_nova() {",
'  echo "[Nova] Removing temporary Nova integration"',
'  sed -i \\'/source "drivers\\/kernelsu\\/Kconfig"/d\\' "$ROOT/drivers/Kconfig" 2>/dev/null || true',
'  sed -i \\'/obj-$(CONFIG_KSU) += kernelsu\\//d\\' "$ROOT/drivers/Makefile" 2>/dev/null || true',
'  rm -f "$ROOT/drivers/kernelsu"',
'  ln -sfn ../KernelSU/kernel "$ROOT/drivers/kernelsu"',
"}"
]
setup_block = "\n".join(setup_lines) + "\n"
replace_once("cleanup_ksu() {", setup_block + "cleanup_ksu() {", "insert Nova functions")

old_dispatch = "\n".join([
'if [ "$KSU" = "1" ] && [ "$PACK_ONLY" != "1" ]; then',
"  setup_ksu",
"  trap cleanup_ksu EXIT",
"fi"
])
new_dispatch = "\n".join([
'if [ "$KSU" = "1" ] && [ "$PACK_ONLY" != "1" ]; then',
'  if [ "$NOVA" = "1" ]; then',
"    setup_nova",
"    trap cleanup_nova EXIT",
"  else",
"    setup_ksu",
"    trap cleanup_ksu EXIT",
"  fi",
"fi"
])
replace_once(old_dispatch, new_dispatch, "Nova setup dispatch")

verify_anchor = "  verify_memopt_config\n  make CFLAGS="
verify_lines = "\n".join([
"  verify_memopt_config",
'  grep -qx "CONFIG_KPROBES=y" out/.config || { echo "[Nova] CONFIG_KPROBES is not y"; exit 1; }',
'  grep -qx "CONFIG_EXT4_FS=y" out/.config || { echo "[Nova] CONFIG_EXT4_FS is not y"; exit 1; }',
'  if [ "$NOVA" = "1" ]; then grep -qx "CONFIG_KSU=y" out/.config || { echo "[Nova] CONFIG_KSU is not y"; exit 1; }; fi',
"  make CFLAGS="
])
replace_once(verify_anchor, verify_lines, "pre-build config verification")

# Linux 4.19 does not define MODULE_IMPORT_NS. Guard only that upstream Nova line.
nova_init = root / "SukiSU-Nova-main/kernel/core/init.c"
if not nova_init.is_file():
    raise SystemExit(f"Nova init.c missing: {nova_init}")
source = nova_init.read_text()
namespace_line = "MODULE_IMPORT_NS(VFS_internal_I_am_really_a_filesystem_and_am_NOT_a_driver);"
if source.count(namespace_line) != 1:
    raise SystemExit(f"expected one MODULE_IMPORT_NS line in {nova_init}, got {source.count(namespace_line)}")
source = source.replace(namespace_line, "#ifdef MODULE_IMPORT_NS\n" + namespace_line + "\n#endif", 1)
nova_init.write_text(source)

script.write_text(s)
print(f"[Nova] patched original build script: {script}")
print(f"[Nova] guarded legacy namespace import: {nova_init}")
PYEDIT

bash -n "$SCRIPT"
echo "[Nova] helper syntax and patched build script syntax verified"
