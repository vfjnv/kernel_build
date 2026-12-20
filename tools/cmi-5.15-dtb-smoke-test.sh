#!/usr/bin/env bash
set -euo pipefail

TARGET_REPO="ClEirayiya/MI10U_5.15"
TARGET_REF="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"

mkdir -p work
curl -fL --retry 5 "https://codeload.github.com/\${TARGET_REPO}/zip/\${TARGET_REF}" -o work/target.zip
unzip -q work/target.zip -d work/target-unpacked
mv "$(find work/target-unpacked -mindepth 1 -maxdepth 1 -type d | head -1)" work/kernel
cd work/kernel

python3 - <<'PY'
from pathlib import Path
p = Path("arch/arm64/boot/dts/qcom/sm8250-mtp.dts")
s = p.read_text()
old_model = 'model = "Qualcomm Technologies, Inc. SM8250 MTP";'
old_compat = 'compatible = "qcom,sm8250-mtp", "qcom,sm8250";'
assert old_model in s and old_compat in s, "Unexpected upstream MTP DTS layout"
s = s.replace(old_model, 'model = "Xiaomi Mi 10 Pro (cmi) - 5.15 bring-up scaffold";', 1)
s = s.replace(old_compat, 'compatible = "xiaomi,cmi", "qcom,sm8250";', 1)
s = s.replace('/ {\n\tmodel = "Xiaomi Mi 10 Pro (cmi) - 5.15 bring-up scaffold";',
'''/ {
\t/*
\t * CMI bring-up scaffold only:
\t * based on the upstream SM8250 MTP reference board to prove that the
\t * mainline 5.15 DTS toolchain can build a separate CMI DTB.
\t * It is NOT a validated CMI hardware description and MUST NOT be flashed.
\t * CMI panel/touch/camera/charging/GPIO/PMIC differences remain to be ported.
\t */
\tmodel = "Xiaomi Mi 10 Pro (cmi) - 5.15 bring-up scaffold";''', 1)
Path("arch/arm64/boot/dts/qcom/cmi-5.15.dts").write_text(s)
PY

grep -q 'cmi-5.15.dtb' arch/arm64/boot/dts/qcom/Makefile || \
  printf '\ndtb-$(CONFIG_ARCH_QCOM) += cmi-5.15.dtb\n' >> arch/arm64/boot/dts/qcom/Makefile

make ARCH=arm64 defconfig
scripts/config --enable ARCH_QCOM
make ARCH=arm64 olddefconfig
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j2 arch/arm64/boot/dts/qcom/cmi-5.15.dtb

test -s arch/arm64/boot/dts/qcom/cmi-5.15.dtb
dtc -I dtb -O dts arch/arm64/boot/dts/qcom/cmi-5.15.dtb > cmi-5.15-built.dts
grep -q 'Xiaomi Mi 10 Pro (cmi)' cmi-5.15-built.dts
grep -q 'xiaomi,cmi' cmi-5.15-built.dts
mkdir -p ../../../../../../out
cp arch/arm64/boot/dts/qcom/cmi-5.15.dtb ../../../../../../out/
cp arch/arm64/boot/dts/qcom/cmi-5.15.dts ../../../../../../out/
cp cmi-5.15-built.dts ../../../../../../out/
sha256sum ../../../../../../out/cmi-5.15.dtb | tee ../../../../../../out/SHA256SUMS.txt
