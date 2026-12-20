#!/usr/bin/env bash
set -euo pipefail

ROOT="$(pwd)"
WORK="$ROOT/work-fts-minimal"
OUT="$ROOT/out"
LOG="$OUT/fts-minimal-port-build.log"
mkdir -p "$WORK" "$OUT"
: > "$LOG"

KERNEL_COMMIT="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"
UMI_COMMIT="0037f5f22e49146472a8032d56d679219d58b2de"
UMI_FTS_URL="https://raw.githubusercontent.com/colorgarden/umi-mainline/$UMI_COMMIT/patches/fts-umi.c"

echo "[1/6] Fetch target Linux 5.15.195 source" | tee -a "$LOG"
curl -L --fail --retry 3 -o "$WORK/kernel.zip" "https://github.com/ClEirayiya/MI10U_5.15/archive/$KERNEL_COMMIT.zip"
mkdir -p "$WORK/kernel-src"
unzip -q -o "$WORK/kernel.zip" -d "$WORK/kernel-src"
KERNEL_DIR="$(find "$WORK/kernel-src" -maxdepth 1 -type d -name 'MI10U_5.15-*' | head -n1)"
test -n "$KERNEL_DIR"
cd "$KERNEL_DIR"

echo "[2/6] Import the firmware-safe ST FTS protocol driver" | tee -a "$LOG"
curl -L --fail --retry 3 -o drivers/input/touchscreen/fts-cmi.c "$UMI_FTS_URL"

echo "[3/6] Adapt the driver to CMI and Linux 5.15 platform APIs" | tee -a "$LOG"
python3 - <<'PY'
from pathlib import Path

p = Path("drivers/input/touchscreen/fts-cmi.c")
s = p.read_text()

# Keep the known FTS protocol implementation, but bind it to an explicit CMI
# compatible and read the bus address from a non-reg property on a platform node.
s = s.replace(
    '{ .compatible = "st,fts-umi" },',
    '{ .compatible = "xiaomi,cmi-st-fts" },\n\t{ .compatible = "st,fts-umi" },',
    1
)
s = s.replace(
    'of_property_read_u32(dev->of_node, "reg", &addr);',
    'of_property_read_u32(dev->of_node, "i2c-address", &addr);',
    1
)
s = s.replace('static void fts_remove(struct platform_device *pdev)',
              'static int fts_remove(struct platform_device *pdev)', 1)
needle = '\tfts_power_off(ts);\n\tmutex_unlock(&ts->lock);\n}'
replacement = '\tfts_power_off(ts);\n\tmutex_unlock(&ts->lock);\n\treturn 0;\n}'
assert needle in s, "remove function body changed"
s = s.replace(needle, replacement, 1)
s = s.replace(
    'static DEFINE_SIMPLE_DEV_PM_OPS(fts_pm_ops, fts_suspend, fts_resume);',
    'static const struct dev_pm_ops fts_pm_ops = {\n'
    '\t.suspend = fts_suspend,\n'
    '\t.resume = fts_resume,\n'
    '};',
    1
)
s = s.replace('.pm = pm_sleep_ptr(&fts_pm_ops),', '.pm = &fts_pm_ops,', 1)
s = s.replace('.name = "fts-umi",', '.name = "fts-cmi",', 1)
s = s.replace(
    'MODULE_DESCRIPTION("STMicroelectronics FTS5 touchscreen for Xiaomi Mi 10 (umi)");',
    'MODULE_DESCRIPTION("STMicroelectronics FTS5 touchscreen for Xiaomi Mi 10 Pro (cmi)");',
    1
)
p.write_text(s)
PY

echo "[3b] Add the CMI J1S panel compatible" | tee -a "$LOG"
python3 - <<'PY'
from pathlib import Path
p = Path("drivers/gpu/drm/panel/panel-j1s.c")
s = p.read_text()
old = '{ .compatible = "cas,j1s-42-02-0a" },'
new = old + '\n\t{ .compatible = "xiaomi,cmi-j1s-42-02-02" },'
assert old in s, "J1S panel compatible table changed unexpectedly"
p.write_text(s.replace(old, new, 1))
PY

echo "[4/6] Wire Kconfig and Makefile" | tee -a "$LOG"
if ! grep -q 'config TOUCHSCREEN_FTS_CMI' drivers/input/touchscreen/Kconfig; then
cat >> drivers/input/touchscreen/Kconfig <<'EOF'

config TOUCHSCREEN_FTS_CMI
	tristate "STMicroelectronics FTS5 touchscreen for Xiaomi Mi 10 Pro"
	depends on OF && GPIOLIB && INPUT && REGULATOR
	help
	  Firmware-safe basic multitouch driver for the ST FTS controller
	  used by Xiaomi Mi 10 Pro (cmi). It does not write controller flash.
EOF
fi
grep -q 'fts-cmi.o' drivers/input/touchscreen/Makefile || \
  printf '\nobj-$(CONFIG_TOUCHSCREEN_FTS_CMI) += fts-cmi.o\n' >> drivers/input/touchscreen/Makefile

echo "[5/6] Configure ARM64 and prepare headers" | tee -a "$LOG"
chmod +x scripts/config
make ARCH=arm64 LLVM=1 defconfig 2>&1 | tee -a "$LOG"
scripts/config --enable INPUT
scripts/config --enable INPUT_TOUCHSCREEN
scripts/config --enable GPIOLIB
scripts/config --enable REGULATOR
scripts/config --enable TOUCHSCREEN_FTS_CMI
scripts/config --enable DRM
scripts/config --enable DRM_PANEL_J1S
scripts/config --enable DRM_MIPI_DSI
make ARCH=arm64 LLVM=1 olddefconfig 2>&1 | tee -a "$LOG"
make ARCH=arm64 LLVM=1 -j2 prepare 2>&1 | tee -a "$LOG"

echo "[6/6] Compile CMI FTS and J1S panel driver objects" | tee -a "$LOG"
set +e
make ARCH=arm64 LLVM=1 -j2 drivers/input/touchscreen/fts-cmi.o 2>&1 | tee -a "$LOG"
RC_FTS=${PIPESTATUS[0]}
make ARCH=arm64 LLVM=1 -j2 drivers/gpu/drm/panel/panel-j1s.o 2>&1 | tee -a "$LOG"
RC_PANEL=${PIPESTATUS[0]}
set -e

{
  echo "FTS_CMI_OBJECT_EXIT=$RC_FTS"
  echo "J1S_PANEL_OBJECT_EXIT=$RC_PANEL"
  echo "KERNEL_VERSION=$(make -s kernelversion)"
  echo "KERNEL_COMMIT=$KERNEL_COMMIT"
  echo "UMI_DRIVER_COMMIT=$UMI_COMMIT"
} | tee -a "$LOG"

if [ "$RC_FTS" -ne 0 ] || [ "$RC_PANEL" -ne 0 ]; then
  exit 1
fi

echo "CMI firmware-safe FTS driver and J1S panel object compilation passed; no boot image produced." | tee -a "$LOG"
