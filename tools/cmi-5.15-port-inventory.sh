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
  echo "## Pinned source trees"
  echo "- Target: https://github.com/${TARGET_REPO} @ ${TARGET_REF}"
  echo "- Target kernel: $(sed -n 's/^VERSION = //p' "$target/Makefile").$(sed -n 's/^PATCHLEVEL = //p' "$target/Makefile").$(sed -n 's/^SUBLEVEL = //p' "$target/Makefile")"
  echo "- Donor: https://github.com/${DONOR_REPO}"
  echo "- Donor kernel: $(sed -n 's/^VERSION = //p' "$donor/Makefile").$(sed -n 's/^PATCHLEVEL = //p' "$donor/Makefile").$(sed -n 's/^SUBLEVEL = //p' "$donor/Makefile")"
  echo
  echo "## Target CMI board files"
  find "$target/arch/arm64/boot/dts" -type f \( -iname '*cas*.dts' -o -iname '*cmi*.dts' -o -iname '*cmi*.dtsi' \) -printf '  - %P\n' | sort || true
  echo
  echo "## Donor CMI board files"
  for f in \
    arch/arm64/boot/dts/vendor/qcom/cmi-sm8250-overlay.dts \
    arch/arm64/boot/dts/vendor/qcom/cmi-sm8250.dtsi \
    arch/arm64/boot/dts/vendor/qcom/cmi-pinctrl.dtsi \
    arch/arm64/boot/dts/vendor/qcom/cmi-sm8250-camera-sensor-mtp.dtsi \
    arch/arm64/boot/dts/vendor/qcom/cmi-audio-overlay.dtsi \
    arch/arm64/configs/cmi_defconfig \
    arch/arm64/configs/vendor/xiaomi/cmi.config; do
    if test -f "$donor/$f"; then
      printf -- '- PRESENT: `%s` (%s bytes)\n' "$f" "$(wc -c < "$donor/$f")"
    else
      printf -- '- ABSENT: `%s`\n' "$f"
    fi
  done
  echo
  echo "## Driver subsystem availability in donor vs target"
  for spec in \
    "CMI FTS SPI touchscreen|drivers/input/touchscreen/fts_spi" \
    "Xiaomi touchfeature|drivers/input/touchscreen/xiaomi" \
    "Goodix FOD fingerprint|drivers/input/fingerprint/goodix_fod" \
    "Qualcomm camera stack|drivers/media/platform/msm/camera_v2" \
    "CMI power / charge ICs|drivers/power/supply" \
    "Qualcomm SDE display|drivers/gpu/drm/msm"; do
    label=${spec%%|*}; path=${spec#*|}
    if test -d "$donor/$path"; then donor_status="present"; else donor_status="missing"; fi
    if test -d "$target/$path"; then target_status="present"; else target_status="missing"; fi
    printf -- '- **%s** — donor: %s; target: %s (%s)\n' "$label" "$donor_status" "$target_status" "$path"
  done
  echo
  echo "## CMI-specific donor driver files"
  find "$donor/drivers/input/touchscreen/fts_spi" "$donor/drivers/input/touchscreen/xiaomi" "$donor/drivers/input/fingerprint/goodix_fod" "$donor/drivers/power/supply" -maxdepth 2 -type f \( -iname '*fts*' -o -iname '*xiaomi*' -o -iname '*goodix*' -o -iname '*bq2597*' -o -iname '*ln8282*' -o -iname '*rx1619*' -o -iname '*9415*' \) -printf '  - %P (%s bytes)\n' 2>/dev/null | sort | head -100
  echo
  echo "## Interpretation"
  echo "The donor is a downstream Android 4.19.325 CMI kernel, not a 5.15 source tree. It contains the real CMI board DTS and vendor driver families, but those files are not drop-in compatible with ACK 5.15."
  echo "The target is a CAS mainline/bring-up tree with only a CAS board DTS. A working MIUI 14 CMI port requires a compatible SM8250 Android 5.15 vendor base, porting/reworking CMI DTS and all required vendor drivers, and matching the Android vendor module interface."
  echo "No flashable image is produced by this inventory. Keep the stock DTBO unchanged and do not flash the CAS baseline artifact."
} > "$report"
cat "$report"
