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

echo "[Nova] Original build_n0kernel.sh relevant lines:"
grep -nE 'KPROBES|EXT4_FS|apply_config_extras|apply_ksu_switch' "$SCRIPT" || true
echo "[Nova] Original apply_config_extras() and apply_ksu_switch() definitions:"
sed -n '/^apply_config_extras() {/,/^}/p; /^apply_ksu_switch() {/,/^}/p' "$SCRIPT"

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
# Print the complete upstream function, then replace it by function boundaries (no regex).
start = s.find("apply_config_extras() {")
if start < 0:
    raise SystemExit("[Nova] apply_config_extras() start not found")
end = s.find("\n}", start)
if end < 0:
    raise SystemExit("[Nova] apply_config_extras() closing brace not found")
end += 2
print("[Nova] Original apply_config_extras():")
print(s[start:end])
new_extras = """apply_config_extras() {
  scripts/config --file out/.config \\
    --enable LTO_CLANG \\
    --enable KALLSYMS \\
    --enable LD_DEAD_CODE_DATA_ELIMINATION \\
    --enable MODULES \\
    --enable MODULE_FORCE_LOAD \\
    --enable KPROBES \\
    --enable EXT4_FS \\
    --disable KPM

  make $MAKE_ARGS olddefconfig

  scripts/config --file out/.config \\
    --enable KPROBES \\
    --enable EXT4_FS

  make $MAKE_ARGS olddefconfig

  grep -E "^(CONFIG_(MODULES|KPROBES|EXT4_FS|KSU|KALLSYMS)=y|# CONFIG_KPM is not set)$" out/.config
}"""
s = s[:start] + new_extras + s[end:]

# Replace apply_ksu_switch by function boundaries too; do not depend on upstream formatting.
start = s.find("apply_ksu_switch() {")
if start < 0:
    raise SystemExit("[Nova] apply_ksu_switch() start not found")
end = s.find("\n}", start)
if end < 0:
    raise SystemExit("[Nova] apply_ksu_switch() closing brace not found")
end += 2
print("[Nova] Original apply_ksu_switch():")
print(s[start:end])
new_switch = """apply_ksu_switch() {
  if [ "$NOVA" = "1" ]; then
    scripts/config --file out/.config \\
      --enable MODULES \\
      --enable KPROBES \\
      --enable EXT4_FS \\
      --enable KSU \\
      --enable KALLSYMS \\
      --disable KPM
  elif [ "$KSU" = "1" ]; then
    scripts/config --file out/.config \\
      --enable KSU \\
      --enable KSU_SUSFS \\
      --enable KSU_SUSFS_SUS_OVERLAYFS \\
      --enable KSU_SUSFS_SUS_SU \\
      --disable KPM
  else
    scripts/config --file out/.config --disable KSU
  fi
}"""
s = s[:start] + new_switch + s[end:]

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
    ./scripts/config --file out/.config --enable MODULES --enable KPROBES --enable EXT4_FS --enable KALLSYMS --disable KPM
    make $MAKE_ARGS olddefconfig
    echo "[Nova] Final required config:"
    grep -E "^(CONFIG_(MODULES|KPROBES|EXT4_FS|KSU|KALLSYMS)=y|# CONFIG_KPM is not set)$" out/.config
    grep -qx "CONFIG_MODULES=y" out/.config || { echo "[Nova] CONFIG_MODULES is not y"; exit 1; }
    grep -qx "CONFIG_KPROBES=y" out/.config || { echo "[Nova] CONFIG_KPROBES is not y"; exit 1; }
    grep -qx "CONFIG_EXT4_FS=y" out/.config || { echo "[Nova] CONFIG_EXT4_FS is not y"; exit 1; }
    grep -qx "CONFIG_KSU=y" out/.config || { echo "[Nova] CONFIG_KSU is not y"; exit 1; }
    grep -qx "CONFIG_KALLSYMS=y" out/.config || { echo "[Nova] CONFIG_KALLSYMS is not y"; exit 1; }
    grep -qx "# CONFIG_KPM is not set" out/.config || { echo "[Nova] CONFIG_KPM unexpectedly enabled"; exit 1; }
  fi
  verify_memopt_config
''' , "post-olddefconfig final force and verification")
script.write_text(s)

# Validate only the function we intentionally replaced. Other upstream
# scripts/config calls are outside this Nova change and must not block it.
extras_start = s.find("apply_config_extras() {")
extras_end = s.find("\n}", extras_start)
if extras_start < 0 or extras_end < 0:
    raise SystemExit("[Nova] cannot locate patched apply_config_extras() for validation")
extras_body = s[extras_start:extras_end + 2]
for line in extras_body.splitlines():
    if "-e CONFIG_" in line or "-d CONFIG_" in line:
        raise SystemExit(f"[Nova] invalid CONFIG_ prefix inside patched apply_config_extras(): {line}")
if "-d CONFIG_KPROBES" in s:
    raise SystemExit("[Nova] forbidden '-d CONFIG_KPROBES' remains in build_n0kernel.sh")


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


# Linux 4.19 exposes page-table definitions through <linux/mm.h> ->
# <asm/pgtable.h>; it does not provide the newer <linux/pgtable.h>.
# <linux/uaccess.h> supplies arm64 untagged_addr() on this kernel.
python3 - "$NOVA_ROOT/kernel/feature/sucompat.c" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
lines = s.splitlines(keepends=True)
matches = [line for line in lines if line.strip() == "#include <linux/pgtable.h>"]
if len(matches) != 1:
    raise SystemExit(f"[Nova] expected one pgtable include line, found {len(matches)}")
if sum(1 for line in lines if line.strip() == "#include <linux/mm.h>") != 1:
    raise SystemExit("[Nova] expected linux/mm.h include in sucompat.c")
if sum(1 for line in lines if line.strip() == "#include <linux/uaccess.h>") != 1:
    raise SystemExit("[Nova] expected linux/uaccess.h include in sucompat.c")
s = "".join(line for line in lines if line.strip() != "#include <linux/pgtable.h>")
p.write_text(s)
if "#include <linux/pgtable.h>" in s:
    raise SystemExit("[Nova] linux/pgtable.h compatibility removal failed")

# Linux 4.19 has strncpy_from_user(), but not the later
# strncpy_from_user_nofault() API. Keep the two pathname probes compatible
# with the same API already used by this file's execve path.
if s.count("strncpy_from_user_nofault(path, *filename_user, sizeof(path));") != 2:
    raise SystemExit("[Nova] expected exactly two nofault pathname copies")
s = s.replace(
    "strncpy_from_user_nofault(path, *filename_user, sizeof(path));",
    "if (strncpy_from_user(path, *filename_user, sizeof(path)) < 0)\\n        goto do_orig_facessat;",
    1
)
s = s.replace(
    "strncpy_from_user_nofault(path, *filename_user, sizeof(path));",
    "if (strncpy_from_user(path, *filename_user, sizeof(path)) < 0)\\n        goto do_orig_stat;",
    1
)
if "strncpy_from_user_nofault" in s:
    raise SystemExit("[Nova] nofault API remains in sucompat.c")
p.write_text(s)
print("[Nova] Linux 4.19 sucompat header and uaccess compatibility patches applied")
PY

if ! bash -n "$SCRIPT"; then
  echo "[Nova] bash -n build_n0kernel.sh FAILED" >&2
  exit 1
fi
echo "[Nova] bash -n build_n0kernel.sh passed"
echo "[Nova] helper and patched build script syntax verified"
