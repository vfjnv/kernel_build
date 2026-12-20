#!/usr/bin/env bash
set -euo pipefail

ROOT="$(pwd)"
WORK="$ROOT/work-fts-v521"
OUT="$ROOT/out"
LOG="$OUT/fts-v521-port-build.log"
mkdir -p "$WORK" "$OUT"
: > "$LOG"

KERNEL_REPO="https://github.com/ClEirayiya/MI10U_5.15.git"
KERNEL_COMMIT="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"
VENDOR_REPO="https://github.com/MiCode/Xiaomi_Kernel_OpenSource.git"
VENDOR_COMMIT="64b40409431988d060f7484369c8c2d7deca1bb3"

echo "[1/7] Fetch target 5.15.195 kernel source" | tee -a "$LOG"
curl -L --fail --retry 3 -o "$WORK/kernel.zip" "https://github.com/ClEirayiya/MI10U_5.15/archive/$KERNEL_COMMIT.zip"
mkdir -p "$WORK/kernel-src"
unzip -q -o "$WORK/kernel.zip" -d "$WORK/kernel-src"
KERNEL_DIR="$(find "$WORK/kernel-src" -maxdepth 1 -type d -name 'MI10U_5.15-*' | head -n1)"
test -n "$KERNEL_DIR"
echo "Kernel source: $KERNEL_DIR" | tee -a "$LOG"

echo "[2/7] Sparse-checkout official CMI 4.19.113 touch/display notifier sources" | tee -a "$LOG"
git clone --depth 1 --filter=blob:none --sparse --branch cmi-r-oss "$VENDOR_REPO" "$WORK/vendor-cmi"
ACTUAL_VENDOR_COMMIT="$(git -C "$WORK/vendor-cmi" rev-parse HEAD)"
echo "Vendor source commit: $ACTUAL_VENDOR_COMMIT" | tee -a "$LOG"
if [ "$ACTUAL_VENDOR_COMMIT" != "$VENDOR_COMMIT" ]; then
  echo "Vendor branch moved; expected $VENDOR_COMMIT" | tee -a "$LOG"
  exit 2
fi
git -C "$WORK/vendor-cmi" sparse-checkout set --no-cone \
  'drivers/input/touchscreen/fts_521/**' \
  'drivers/input/touchscreen/xiaomi/**' \
  '/drivers/gpu/drm/drm_notifier_mi.c' \
  '/include/drm/drm_notifier_mi.h'

echo "[3/7] Import CMI FTS V521 and Xiaomi touch-feature sources" | tee -a "$LOG"
mkdir -p "$KERNEL_DIR/drivers/input/touchscreen" "$KERNEL_DIR/drivers/gpu/drm" "$KERNEL_DIR/include/drm"
cp -a "$WORK/vendor-cmi/drivers/input/touchscreen/fts_521" "$KERNEL_DIR/drivers/input/touchscreen/"
cp -a "$WORK/vendor-cmi/drivers/input/touchscreen/xiaomi" "$KERNEL_DIR/drivers/input/touchscreen/"
cp "$WORK/vendor-cmi/drivers/gpu/drm/drm_notifier_mi.c" "$KERNEL_DIR/drivers/gpu/drm/"
cp "$WORK/vendor-cmi/include/drm/drm_notifier_mi.h" "$KERNEL_DIR/include/drm/"

cd "$KERNEL_DIR"
echo "[3b] Add CMI panel compatible to the existing J1S DRM panel driver" | tee -a "$LOG"
python3 - <<'PY'
from pathlib import Path
p = Path("drivers/gpu/drm/panel/panel-j1s.c")
s = p.read_text()
old = '{ .compatible = "cas,j1s-42-02-0a" },'
new = old + '\n\t{ .compatible = "xiaomi,cmi-j1s-42-02-02" },'
assert old in s, "J1S panel compatible table changed unexpectedly"
s = s.replace(old, new, 1)
p.write_text(s)
PY

echo "[3c] Port removed time APIs and minor input-code compatibility" | tee -a "$LOG"
python3 - <<'PY'
from pathlib import Path

base = Path("drivers/input/touchscreen/fts_521")

p = base / "fts.c"
s = p.read_text()
s = s.replace("#include <linux/rtc.h>", "#include <linux/rtc.h>\n#include <linux/timekeeping.h>", 1)
s = s.replace("struct timespec current_time;", "struct timespec64 current_time;")
s = s.replace("getnstimeofday(&current_time);", "ktime_get_real_ts64(&current_time);")
s = s.replace("rtc_time_to_tm(current_time.tv_sec, &utc_time);", "rtc_time64_to_tm(current_time.tv_sec, &utc_time);")
s = s.replace("%100s", "%99s")
if "#ifndef BTN_INFO" not in s:
    s = s.replace("#include <linux/power_supply.h>",
                  "#include <linux/power_supply.h>\n\n#ifndef BTN_INFO\n#define BTN_INFO KEY_INFO\n#endif", 1)
start = s.index("\t\tinput_report_abs(info->input_dev, ABS_MT_POSITION_X, x);")
end = s.index("#ifdef CONFIG_TOUCHSCREEN_FOD", start)
block = s[start:end]
block = "\n".join(line[1:] if line.startswith("\t") else line for line in block.splitlines())
s = s[:start] + block + "\n" + s[end:]
p.write_text(s)

p = base / "fts_proc.c"
s = p.read_text().replace("%100s", "%99s")
p.write_text(s)

p = base / "fts_lib" / "ftsTime.h"
s = p.read_text()
s = s.replace("#include <linux/time.h>", "#include <linux/time64.h>")
s = s.replace("struct timespec start;", "struct timespec64 start;")
s = s.replace("struct timespec end;", "struct timespec64 end;")
p.write_text(s)

p = base / "fts_lib" / "ftsTime.c"
s = p.read_text()
s = s.replace("#include <linux/time.h>", "#include <linux/time64.h>\n#include <linux/timekeeping.h>")
s = s.replace("w->start = current_kernel_time();", "ktime_get_real_ts64(&w->start);")
s = s.replace("w->end = current_kernel_time();", "ktime_get_real_ts64(&w->end);")
p.write_text(s)
PY

echo "[4/7] Wire Kconfig and Makefiles" | tee -a "$LOG"
grep -q 'drivers/input/touchscreen/fts_521/Kconfig' "$KERNEL_DIR/drivers/input/touchscreen/Kconfig" || \
  printf '\nsource "drivers/input/touchscreen/fts_521/Kconfig"\n' >> "$KERNEL_DIR/drivers/input/touchscreen/Kconfig"
grep -q 'drivers/input/touchscreen/xiaomi/Kconfig' "$KERNEL_DIR/drivers/input/touchscreen/Kconfig" || \
  printf 'source "drivers/input/touchscreen/xiaomi/Kconfig"\n' >> "$KERNEL_DIR/drivers/input/touchscreen/Kconfig"
grep -q 'CONFIG_TOUCHSCREEN_ST_FTS_V521' "$KERNEL_DIR/drivers/input/touchscreen/Makefile" || \
  printf '\nobj-$(CONFIG_TOUCHSCREEN_ST_FTS_V521) += fts_521/\n' >> "$KERNEL_DIR/drivers/input/touchscreen/Makefile"
grep -q 'CONFIG_TOUCHSCREEN_XIAOMI_TOUCHFEATURE' "$KERNEL_DIR/drivers/input/touchscreen/Makefile" || \
  printf 'obj-$(CONFIG_TOUCHSCREEN_XIAOMI_TOUCHFEATURE) += xiaomi/\n' >> "$KERNEL_DIR/drivers/input/touchscreen/Makefile"
grep -q 'drm_notifier_mi.o' "$KERNEL_DIR/drivers/gpu/drm/Makefile" || \
  printf '\ndrm-y += drm_notifier_mi.o\n' >> "$KERNEL_DIR/drivers/gpu/drm/Makefile"

echo "[5/7] Configure ARM64 kernel for the CMI stock touch stack" | tee -a "$LOG"
cd "$KERNEL_DIR"
chmod +x scripts/config
make ARCH=arm64 LLVM=1 defconfig 2>&1 | tee -a "$LOG"
scripts/config --enable I2C
scripts/config --enable INPUT
scripts/config --enable INPUT_TOUCHSCREEN
scripts/config --enable REGULATOR
scripts/config --enable DRM
scripts/config --enable TOUCHSCREEN_ST_FTS_V521
scripts/config --enable TOUCHSCREEN_FOD
scripts/config --enable TOUCHSCREEN_ST_DEBUG_FS
scripts/config --enable TOUCHSCREEN_XIAOMI_TOUCHFEATURE
scripts/config --enable DRM_PANEL_J1S
scripts/config --enable DRM_MIPI_DSI
scripts/config --enable BACKLIGHT_CLASS_DEVICE
make ARCH=arm64 LLVM=1 olddefconfig 2>&1 | tee -a "$LOG"

echo "[6/7] Prepare kernel headers" | tee -a "$LOG"
make ARCH=arm64 LLVM=1 -j2 prepare 2>&1 | tee -a "$LOG"

echo "[7/7] Compile CMI FTS V521, Xiaomi touch feature, and DRM notifier objects" | tee -a "$LOG"
set +e
make ARCH=arm64 LLVM=1 -j2 drivers/input/touchscreen/fts_521/ 2>&1 | tee -a "$LOG"
RC_FTS=${PIPESTATUS[0]}
make ARCH=arm64 LLVM=1 -j2 drivers/input/touchscreen/xiaomi/ 2>&1 | tee -a "$LOG"
RC_XIAOMI=${PIPESTATUS[0]}
make ARCH=arm64 LLVM=1 -j2 drivers/gpu/drm/drm_notifier_mi.o 2>&1 | tee -a "$LOG"
RC_DRM=${PIPESTATUS[0]}
make ARCH=arm64 LLVM=1 -j2 drivers/gpu/drm/panel/panel-j1s.o 2>&1 | tee -a "$LOG"
RC_PANEL=${PIPESTATUS[0]}
set -e

{
  echo "FTS_V521_OBJECT_EXIT=$RC_FTS"
  echo "XIAOMI_TOUCH_OBJECT_EXIT=$RC_XIAOMI"
  echo "DRM_NOTIFIER_OBJECT_EXIT=$RC_DRM"
  echo "J1S_PANEL_OBJECT_EXIT=$RC_PANEL"
  echo "KERNEL_VERSION=$(make -s kernelversion)"
  echo "VENDOR_COMMIT=$ACTUAL_VENDOR_COMMIT"
  echo "KERNEL_COMMIT=$KERNEL_COMMIT"
} | tee -a "$LOG"

if [ "$RC_FTS" -ne 0 ] || [ "$RC_XIAOMI" -ne 0 ] || [ "$RC_DRM" -ne 0 ] || [ "$RC_PANEL" -ne 0 ]; then
  exit 1
fi

echo "CMI FTS V521 driver smoke test passed (object compilation only; no boot image produced)." | tee -a "$LOG"
