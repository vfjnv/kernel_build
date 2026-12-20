#!/usr/bin/env bash
set -euo pipefail

TARGET_REPO="ClEirayiya/MI10U_5.15"
TARGET_REF="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"
DONOR_REPO="CLCWP/new_kernel_sm8250_mod"

mkdir -p work
curl -fL --retry 5 --retry-delay 3 "https://codeload.github.com/${TARGET_REPO}/zip/${TARGET_REF}" -o work/target.zip
unzip -q work/target.zip -d work/target-unpacked
target_dir=$(find work/target-unpacked -mindepth 1 -maxdepth 1 -type d | head -1)
mv "$target_dir" work/target
git clone --depth=1 "https://github.com/${DONOR_REPO}.git" work/donor

target=work/target
donor=work/donor
report=CMI-5.15-PORT-INVENTORY.md

{
  echo "# CMI → Android 13 ACK 5.15 port inventory"
  echo
  echo "Generated: $(date -u +%FT%TZ)"
  echo
  echo "## Pinned target source"
  echo "- Repository: https://github.com/${TARGET_REPO}"
  echo "- Commit: ${TARGET_REF}"
  echo "- Kernel version: $(sed -n 's/^VERSION = //p' "$target/Makefile").$(sed -n 's/^PATCHLEVEL = //p' "$target/Makefile").$(sed -n 's/^SUBLEVEL = //p' "$target/Makefile")"
  echo "- Existing board DTS files:"
  find "$target/arch/arm64/boot/dts" -type f \( -iname '*cas*.dts' -o -iname '*cmi*.dts' -o -iname '*cmi*.dtsi' \) -printf '  - %P\n' | sort || true
  echo
  echo "## Donor source"
  echo "- Repository: https://github.com/${DONOR_REPO}"
  echo "- Kernel version: $(sed -n 's/^VERSION = //p' "$donor/Makefile").$(sed -n 's/^PATCHLEVEL = //p' "$donor/Makefile").$(sed -n 's/^SUBLEVEL = //p' "$donor/Makefile")"
  echo "- CMI DTS/config references:"
  find "$donor/arch/arm64" -type f \( -iname '*cmi*.dts' -o -iname '*cmi*.dtsi' -o -iname 'cmi*.config' -o -iname 'cmi_defconfig' \) -printf '  - %P\n' | sort | head -100
  echo
  echo "## Target-tree driver presence"
  for pattern in 'sw43404' 'fts_spi' 'TOUCHSCREEN_ST_FTS_V521' 'FINGERPRINT_GOODIX_FOD' 'TECHPACK_CAMERA_XIAOMI' 'BQ2597X_CHARGE_PUMP' 'xiaomi-touch'; do
    if grep -RIl --exclude-dir=.git --exclude='*.o' --exclude='*.cmd' "$pattern" "$target" >/dev/null 2>&1; then
      printf -- '- **FOUND**: `%s`\n' "$pattern"
      grep -RIl --exclude-dir=.git --exclude='*.o' --exclude='*.cmd' "$pattern" "$target" | sed "s#^$target/##" | head -8 | sed 's/^/  - /'
    else
      printf -- '- **MISSING**: `%s`\n' "$pattern"
    fi
  done
  echo
  echo "## Key CMI vendor DTS files (donor)"
  for f in \
    arch/arm64/boot/dts/vendor/xiaomi/cmi-sm8250-overlay.dts \
    arch/arm64/boot/dts/vendor/xiaomi/cmi-sm8250.dtsi \
    arch/arm64/boot/dts/vendor/xiaomi/cmi-pinctrl.dtsi \
    arch/arm64/boot/dts/vendor/xiaomi/cmi-sm8250-camera-sensor-mtp.dtsi \
    arch/arm64/boot/dts/vendor/xiaomi/cmi-audio-overlay.dtsi \
    arch/arm64/configs/cmi_defconfig \
    arch/arm64/configs/vendor/xiaomi/cmi.config; do
    if test -f "$donor/$f"; then
      printf -- '- PRESENT: `%s` (%s bytes)\n' "$f" "$(wc -c < "$donor/$f")"
    else
      printf -- '- ABSENT: `%s`\n' "$f"
    fi
  done
  echo
  echo "## Porting decision"
  echo "This inventory is not a port and produces no flashable image. The donor is a downstream 4.19 Android kernel tree; the target is ACK 5.15. Do not copy the donor DTS wholesale or reuse its vendor modules. A real 5.15 port must reconcile bindings, drivers, Android vendor interfaces, module ABI, and the CMI board DT."
  echo "Keep the stock CMI dtbo untouched. Do not package or flash the CAS baseline as CMI."
} > "$report"

cat "$report"

# Inventory script revision: 2026-12-20.
