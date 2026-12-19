#!/usr/bin/env bash
set -euo pipefail
ROOT="${KERNEL_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SCRIPT="$ROOT/build_n0kernel.sh"
test -f "$SCRIPT" || { echo "build_n0kernel.sh not found under $ROOT"; exit 1; }
python3 - "$SCRIPT" <<'PY'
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
replace_once("    -d CONFIG_KPROBES \\",
             "    -e CONFIG_KPROBES \\", "keep KPROBES enabled")
old_switch = '''apply_ksu_switch() {
  if [ "$KSU" = "1" ]; then
    scripts/config --file out/.config \\
      -e KSU \\
      -e KSU_SUSFS \\
      -e KSU_SUSFS_SUS_OVERLAYFS \\
      -e CONFIG_KSU_SUSFS_SUS_SU \\
      -d CONFIG_KPM
  else
    scripts/config --file out/.config -d KSU
  fi
}'''
new_switch = '''apply_ksu_switch() {
  if [ "$NOVA" = "1" ]; then
    scripts/config --file out/.config \\
      -e CONFIG_KPROBES \\
      -e CONFIG_EXT4_FS \\
      -e CONFIG_KSU \\
      -e CONFIG_KPM \\
      -e CONFIG_KALLSYMS \\
      -e CONFIG_KALLSYMS_ALL
  elif [ "$KSU" = "1" ]; then
    scripts/config --file out/.config \\
      -e KSU \\
      -e KSU_SUSFS \\
      -e KSU_SUSFS_SUS_OVERLAYFS \\
      -e CONFIG_KSU_SUSFS_SUS_SU \\
      -d CONFIG_KPM
  else
    scripts/config --file out/.config -d KSU
  fi
}'''
replace_once(old_switch, new_switch, "Nova config switch")
insert = '''setup_nova() {
  echo "[Nova] Integrating SukiSU-Nova main"
  [ -f "$ROOT/SukiSU-Nova-main/kernel/Kconfig" ] || {
    echo "[Nova] missing SukiSU-Nova kernel/Kconfig"; exit 1; }
  ln -sfn ../SukiSU-Nova-main/kernel "$ROOT/drivers/kernelsu"
  grep -q 'source "drivers/kernelsu/Kconfig"' "$ROOT/drivers/Kconfig" || \\
    sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' "$ROOT/drivers/Kconfig"
  grep -q 'obj-$(CONFIG_KSU) += kernelsu/' "$ROOT/drivers/Makefile" || \\
    printf '\\nobj-$(CONFIG_KSU) += kernelsu/\\n' >> "$ROOT/drivers/Makefile"
  echo "[Nova] Kconfig and Kbuild entries installed"
}
cleanup_nova() {
  echo "[Nova] Removing temporary integration links"
  sed -i '/source "drivers\\/kernelsu\\/Kconfig"/d' "$ROOT/drivers/Kconfig" 2>/dev/null || true
  sed -i '/obj-$(CONFIG_KSU) += kernelsu\\//d' "$ROOT/drivers/Makefile" 2>/dev/null || true
  rm -f "$ROOT/drivers/kernelsu"
  ln -sfn ../KernelSU/kernel "$ROOT/drivers/kernelsu"
}
verify_nova_config() {
  local cfg="$ROOT/out/.config"
  local item
  for item in CONFIG_KPROBES CONFIG_EXT4_FS CONFIG_KSU CONFIG_KPM CONFIG_KALLSYMS CONFIG_KALLSYMS_ALL; do
    grep -qx "$item=y" "$cfg" || {
      echo "[Nova] required config missing: $item=y"; exit 1; }
  done
  echo "[Nova] verified KPROBES/EXT4/KSU/KPM/KALLSYMS config"
}
'''
replace_once("cleanup_ksu() {", insert + "cleanup_ksu() {", "insert Nova setup")
replace_once('''if [ "$KSU" = "1" ] && [ "$PACK_ONLY" != "1" ]; then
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
fi''', "Nova setup dispatch")
replace_once("  make $MAKE_ARGS olddefconfig\n  verify_memopt_config",
             "  make $MAKE_ARGS olddefconfig\n  verify_memopt_config\n  if [ \"$NOVA\" = \"1\" ]; then verify_nova_config; fi",
             "post-defconfig Nova verification")
replace_once("  verify_memopt_config\n  summarize_build_log",
             "  verify_memopt_config\n  if [ \"$NOVA\" = \"1\" ]; then verify_nova_config; fi\n  summarize_build_log",
             "post-build Nova verification")
p.write_text(s)
PY
bash -n "$SCRIPT"
DEFCONFIG="$ROOT/arch/arm64/configs/cmi_defconfig"
test -f "$DEFCONFIG" || { echo "Missing selected defconfig: $DEFCONFIG"; exit 1; }
# Linux 4.19 records KPROBES capability as HAVE_KPROBES in the defconfig.
# The KPROBES option itself is enabled in the generated .config.
grep -Eq "^(CONFIG_HAVE_KPROBES|CONFIG_KPROBES)=y$" "$DEFCONFIG" || {
  echo "cmi_defconfig has neither CONFIG_HAVE_KPROBES=y nor CONFIG_KPROBES=y"; exit 1; }
grep -q '^CONFIG_EXT4_FS=y' "$DEFCONFIG" || { echo "cmi_defconfig missing EXT4_FS"; exit 1; }
echo "[Nova] defconfig capabilities verified: HAVE_KPROBES and EXT4_FS"
echo "Nova integration helper passed syntax and defconfig checks."
