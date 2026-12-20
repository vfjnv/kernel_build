#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(pwd)"
WORK="$REPO_ROOT/work-full-cmi"
KERNEL_COMMIT="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"
UMI_COMMIT="0037f5f22e49146472a8032d56d679219d58b2de"
FTS_URL="https://raw.githubusercontent.com/colorgarden/umi-mainline/$UMI_COMMIT/patches/fts-umi.c"
KERNEL_DIR="$WORK/kernel"
BUILD_DIR="$WORK/build-out"
OUT="$REPO_ROOT/out/full-build"
LOG="$OUT/build.log"

mkdir -p "$WORK" "$OUT"
: > "$LOG"

echo "[1/7] Download pinned Linux 5.15.195 source" | tee -a "$LOG"
curl -L --fail --retry 3 -o "$WORK/kernel.zip" "https://github.com/ClEirayiya/MI10U_5.15/archive/$KERNEL_COMMIT.zip"
mkdir -p "$WORK/source"
unzip -q -o "$WORK/kernel.zip" -d "$WORK/source"
SRC_DIR="$(find "$WORK/source" -maxdepth 1 -type d -name 'MI10U_5.15-*' | head -n1)"
test -n "$SRC_DIR"
mv "$SRC_DIR" "$KERNEL_DIR"

echo "[2/7] Generate CMI device tree and symbol-enabled DTB" | tee -a "$LOG"
SKIP_DTB_MAKE=1 KERNEL_SRC="$KERNEL_DIR" bash "$REPO_ROOT/tools/cmi-5.15-dtb-smoke-test.sh" 2>&1 | tee -a "$LOG"

echo "[3/7] Import firmware-safe FTS driver and add CMI panel match" | tee -a "$LOG"
cd "$KERNEL_DIR"
curl -L --fail --retry 3 -o drivers/input/touchscreen/fts-cmi.c "$FTS_URL"
python3 - <<'PY'
from pathlib import Path

p = Path("drivers/input/touchscreen/fts-cmi.c")
s = p.read_text()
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
assert needle in s, "FTS remove body changed"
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

p = Path("drivers/gpu/drm/panel/panel-j1s.c")
s = p.read_text()
old = '{ .compatible = "cas,j1s-42-02-0a" },'
new = old + '\n\t{ .compatible = "xiaomi,cmi-j1s-42-02-02" },'
assert old in s, "J1S panel compatible table changed"
p.write_text(s.replace(old, new, 1))
PY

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

echo "[4/7] Load the CAS 5.15 working config as the SM8250 baseline" | tee -a "$LOG"
mkdir -p "$BUILD_DIR"
cp cas-extras/config/cas-a131b.config "$BUILD_DIR/.config"
scripts/config --file "$BUILD_DIR/.config" --enable INPUT
scripts/config --file "$BUILD_DIR/.config" --enable INPUT_TOUCHSCREEN
scripts/config --file "$BUILD_DIR/.config" --enable GPIOLIB
scripts/config --file "$BUILD_DIR/.config" --enable REGULATOR
scripts/config --file "$BUILD_DIR/.config" --enable I2C
scripts/config --file "$BUILD_DIR/.config" --enable I2C_QCOM_GENI
scripts/config --file "$BUILD_DIR/.config" --enable POWER_SUPPLY
scripts/config --file "$BUILD_DIR/.config" --enable BATTERY_BQ27XXX
scripts/config --file "$BUILD_DIR/.config" --enable BATTERY_BQ27XXX_I2C
scripts/config --file "$BUILD_DIR/.config" --enable TOUCHSCREEN_FTS_CMI
scripts/config --file "$BUILD_DIR/.config" --enable DRM
scripts/config --file "$BUILD_DIR/.config" --enable DRM_MIPI_DSI
scripts/config --file "$BUILD_DIR/.config" --enable DRM_PANEL_J1S

echo "[5/7] Resolve configuration for CMI" | tee -a "$LOG"
make O="$BUILD_DIR" ARCH=arm64 LLVM=1 LOCALVERSION=-cmi olddefconfig 2>&1 | tee -a "$LOG"
grep -E '^(CONFIG_TOUCHSCREEN_FTS_CMI|CONFIG_DRM_PANEL_J1S|CONFIG_DRM_MSM|CONFIG_DRM_MIPI_DSI|CONFIG_REGULATOR_FIXED_VOLTAGE)=' "$BUILD_DIR/.config" | tee -a "$LOG"

echo "[6/7] Build kernel Image and all DTBs" | tee -a "$LOG"
make O="$BUILD_DIR" ARCH=arm64 LLVM=1 LOCALVERSION=-cmi -j2 Image dtbs 2>&1 | tee -a "$LOG"

echo "[7/7] Collect CMI build outputs" | tee -a "$LOG"
cp "$BUILD_DIR/arch/arm64/boot/Image" "$OUT/Image"
cp "$BUILD_DIR/arch/arm64/boot/dts/qcom/cmi-5.15.dtb" "$OUT/cmi-5.15.dtb"
cp "$REPO_ROOT/out/cmi-5.15-sym.dtb" "$OUT/cmi-5.15-sym.dtb"
cp "$REPO_ROOT/out/cmi-5.15.dts" "$OUT/cmi-5.15.dts"
cp "$REPO_ROOT/out/cmi-5.15-built.dts" "$OUT/cmi-5.15-built.dts"
cp "$BUILD_DIR/.config" "$OUT/cmi-5.15.config"
cp "$BUILD_DIR/include/config/kernel.release" "$OUT/kernel.release" 2>/dev/null || true
(
  cd "$OUT"
  sha256sum Image cmi-5.15.dtb cmi-5.15-sym.dtb cmi-5.15.config > SHA256SUMS.txt
)
{
  echo "KERNEL_COMMIT=$KERNEL_COMMIT"
  echo "KERNEL_VERSION=$(make -s O="$BUILD_DIR" ARCH=arm64 LLVM=1 LOCALVERSION=-cmi kernelversion)"
  echo "FTS_DRIVER_COMMIT=$UMI_COMMIT"
  echo "OUTPUT=Image + CMI DTB + symbol DTB (not a boot.img)"
} | tee -a "$LOG"

echo "CMI 5.15 Image and DTB build completed. Not flashable until boot ramdisk/DTBO integration and device validation." | tee -a "$LOG"
