#!/usr/bin/env bash
set -euo pipefail
ROOT="\${KERNEL_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SCRIPT="$ROOT/build_n0kernel.sh"
test -f "$SCRIPT" || { echo "build_n0kernel.sh not found under $ROOT"; exit 1; }

python3 - "$SCRIPT" <<'PYEDIT'
from pathlib import Path
import sys

p = Path(sys.argv[1])
s = p.read_text()

def replace_once(old, new, label):
    global s
    n = s.count(old)
    if n != 1:
        raise SystemExit(f"{label}: expected one match, got {n}")
    s = s.replace(old, new, 1)

replace_once("KSU=0; PACK_ONLY=0; LOCAL_AK3=0",
             "KSU=0; NOVA=0; PACK_ONLY=0; LOCAL_AK3=0", "option state")
replace_once("    --ksu)       KSU=1;;",
             "    --ksu)       KSU=1;;\n    --nova)      KSU=1; NOVA=1;;", "nova option")
replace_once('OUT_SUFFIX=""\n[ "$KSU" = "1" ] && OUT_SUFFIX="_sukisu-ultra-v3.2.0"',
             'OUT_SUFFIX=""\nif [ "$NOVA" = "1" ]; then OUT_SUFFIX="_sukisu-nova"; elif [ "$KSU" = "1" ]; then OUT_SUFFIX="_sukisu-ultra-v3.2.0"; fi',
             "output suffix")

replace_once("    -d CONFIG_KPROBES \\\\",
             "    -e CONFIG_KPROBES \\\\", "enable KPROBES")
anchor = "    -e CONFIG_KPROBES \\\\"
if s.count(anchor) != 1:
    raise SystemExit("KPROBES enable anchor missing or duplicated")
s = s.replace(anchor, anchor + "\n    -e CONFIG_EXT4_FS \\\\", 1)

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

insert_lines = [
"setup_nova() {",
'  echo "[Nova] Integrating SukiSU-Nova main"',
'  [ -f "$ROOT/SukiSU-Nova-main/kernel/Kconfig" ] || { echo "[Nova] missing SukiSU-Nova kernel/Kconfig"; exit 1; }',
'  ln -sfn ../SukiSU-Nova-main/kernel "$ROOT/drivers/kernelsu"',
'  python3 - "$ROOT/drivers/kernelsu/core/init.c" <<\\'NOVA_PATCH_PY\\'',
"from pathlib import Path",
"import sys",
"p = Path(sys.argv[1])",
"s = p.read_text()",
'line = "MODULE_IMPORT_NS(VFS_internal_I_am_really_a_filesystem_and_am_NOT_a_driver);"',
'if s.count(line) != 1:',
'    raise SystemExit(f"Nova namespace import: expected one exact line in {p}, got {s.count(line)}")',
's = s.replace(line, "#ifdef MODULE_IMPORT_NS\\\\n" + line + "\\\\n#endif", 1)',
"p.write_text(s)",
'print(f"[Nova] guarded MODULE_IMPORT_NS for legacy kernel compatibility: {p}")',
"NOVA_PATCH_PY",
'  grep -q \\'source "drivers/kernelsu/Kconfig"\\' "$ROOT/drivers/Kconfig" || sed -i \\'/endmenu/i source "drivers/kernelsu/Kconfig"\\' "$ROOT/drivers/Kconfig"',
'  grep -q \\'obj-$(CONFIG_KSU) += kernelsu/\\' "$ROOT/drivers/Makefile" || printf \\'\\\\nobj-$(CONFIG_KSU) += kernelsu/\\\\n\\' >> "$ROOT/drivers/Makefile"',
'  echo "[Nova] Kconfig and Kbuild entries installed"',
"}",
"cleanup_nova() {",
'  echo "[Nova] Removing temporary integration links"',
'  sed -i \\'/source "drivers\\\\/kernelsu\\\\/Kconfig"/d\\' "$ROOT/drivers/Kconfig" 2>/dev/null || true',
'  sed -i \\'/obj-$(CONFIG_KSU) += kernelsu\\\\//d\\' "$ROOT/drivers/Makefile" 2>/dev/null || true',
'  rm -f "$ROOT/drivers/kernelsu"',
'  ln -sfn ../KernelSU/kernel "$ROOT/drivers/kernelsu"',
"}",
]
insert = "\n".join(insert_lines) + "\n"
replace_once("cleanup_ksu() {", insert + "cleanup_ksu() {", "insert Nova setup")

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
verify_replacement = "\n".join([
"  verify_memopt_config",
'  if ! grep -qx "CONFIG_KPROBES=y" out/.config; then echo "[Nova] CONFIG_KPROBES is not y"; exit 1; fi',
'  if ! grep -qx "CONFIG_EXT4_FS=y" out/.config; then echo "[Nova] CONFIG_EXT4_FS is not y"; exit 1; fi',
'  if [ "$NOVA" = "1" ] && ! grep -qx "CONFIG_KSU=y" out/.config; then echo "[Nova] CONFIG_KSU is not y"; exit 1; fi',
"  make CFLAGS="
])
replace_once(verify_anchor, verify_replacement, "pre-build config verification")

p.write_text(s)
print(f"[Nova] updated build script: {p}")
PYEDIT

bash -n "$SCRIPT"
echo "[Nova] helper syntax and patched build script syntax verified"
