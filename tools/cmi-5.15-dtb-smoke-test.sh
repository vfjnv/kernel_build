#!/usr/bin/env bash
set -euo pipefail

TARGET_REPO="ClEirayiya/MI10U_5.15"
TARGET_REF="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"

mkdir -p work
# Rebuild the CMI board-ID and hall-switch scaffold from the current 5.15 base.
curl -fL --retry 5 "https://codeload.github.com/${TARGET_REPO}/zip/${TARGET_REF}" -o work/target.zip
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
s = s.replace(old_compat, 'compatible = "xiaomi,cmi", "qcom,sm8250";\n\tqcom,board-id = <36 0>;', 1)
s = s.replace('/ {\n\tmodel = "Xiaomi Mi 10 Pro (cmi) - 5.15 bring-up scaffold";',
'''/ {
	/*
	 * CMI bring-up scaffold only:
	 * based on the upstream SM8250 MTP reference board.
	 * It is NOT a validated CMI hardware description and MUST NOT be flashed.
	 * Panel/touch/camera/charging/PMIC porting is still incomplete.
	 */
	model = "Xiaomi Mi 10 Pro (cmi) - 5.15 bring-up scaffold";''', 1)
# CMI-specific hall switch from the vendor cmi-sm8250.dtsi (GPIO14).
s += """
/ {
	gpio-keys {
		compatible = "gpio-keys";
		label = "gpio-keys";

		hall-key {
			label = "hall_key";
			gpios = <&tlmm 14 GPIO_ACTIVE_LOW>;
			linux,input-type = <5>;
			linux,code = <0>;
			gpio-key,wakeup;
			debounce-interval = <15>;
		};
	};
};
"""
# Map the CMI UFS rails from the vendor overlay to mainline MTP regulator labels.
old_l17 = 'regulator-min-microvolt = <2856000>;\n\t\t\tregulator-max-microvolt = <3008000>;'
new_l17 = 'regulator-min-microvolt = <2504000>;\n\t\t\tregulator-max-microvolt = <2950000>;'
assert old_l17 in s, "Could not locate the MTP LDO17 range for CMI UFS mapping"
s = s.replace(old_l17, new_l17, 1)
s += """
/*
 * CMI UFS rail mapping from cmi-sm8250 common DTS:
 * pm8150_l17 -> mainline vreg_l17a_3p0 (2.504-2.950 V)
 * pm8150_l6  -> vreg_l6a_1p2; pm8150_s4 -> vreg_s4a_1p8
 * pm8150_l5  -> vreg_l5a_0p875; pm8150_l9 -> vreg_l9a_1p2
 */
&ufs_mem_hc {
	status = "okay";
	vcc-supply = <&vreg_l17a_3p0>;
	vcc-max-microamp = <800000>;
	vccq-supply = <&vreg_l6a_1p2>;
	vccq-max-microamp = <800000>;
	vccq2-supply = <&vreg_s4a_1p8>;
	vccq2-max-microamp = <800000>;
};

&ufs_mem_phy {
	status = "okay";
	vdda-phy-supply = <&vreg_l5a_0p875>;
	vdda-max-microamp = <89900>;
	vdda-pll-supply = <&vreg_l9a_1p2>;
	vdda-pll-max-microamp = <18800>;
};
"""
# CMI stock touch controller: ST FTS at QUP SE13, address 0x49.
s += """
/ {
	touch_vddio_vreg: regulator-touch-vddio {
		compatible = "regulator-fixed";
		regulator-name = "disp_vddio_vreg";
		enable-active-high;
		gpio = <&tlmm 69 GPIO_ACTIVE_HIGH>;
	};
};

/* pm8150a_l1 (vendor ldoc1, 1.8 V) maps to mainline vreg_l1c_1p8. */
&i2c13 {
	status = "okay";
	#address-cells = <1>;
	#size-cells = <0>;
	qcom,i2c-touch-active = "st,fts";

	st_fts@49 {
		compatible = "st,fts";
		reg = <0x49>;
		status = "okay";
		interrupt-parent = <&tlmm>;
		interrupts = <39 8>; /* IRQ_TYPE_LEVEL_LOW */
		vdd-supply = <&vreg_l1c_1p8>;
		avdd-supply = <&touch_vddio_vreg>;
		fts,pwr-reg-name = "avdd";
		fts,bus-reg-name = "vdd";
		fts,irq-gpio = <&tlmm 39 0x2008>;
		fts,irq-gpio-name = "fts_irq";
		fts,irq-flags = <0x2008>;
		fts,reset-gpio-enable;
		fts,reset-gpio = <&tlmm 38 0>;
		fts,reset-gpio-name = "fts_rst";
		fts,x-max = <1080>;
		fts,y-max = <2340>;
		fts,fod-lx = <421>;
		fts,fod-ly = <1788>;
		fts,fod-x-size = <238>;
		fts,fod-y-size = <238>;
		fts,default-fw-name = "st_fts_j1.ftb";
		fts,config-array-size = <1>;
		fts,dump-click-count;
		fts,support-fod;
		fts,touch-up-threshold-min = <40>;
		fts,touch-up-threshold-max = <120>;
		fts,touch-up-threshold-def = <80>;
		fts,touch-tolerance-min = <5>;
		fts,touch-tolerance-max = <35>;
		fts,touch-tolerance-def = <25>;
		fts,touch-idletime-min = <0>;
		fts,touch-idletime-max = <12750>;
		fts,touch-idletime-def = <12450>;
		fts,cornerfilter-area-step1 = <100>;
		fts,cornerfilter-area-step2 = <170>;
		fts,cornerfilter-area-step3 = <250>;
	};
};
"""
# CMI J1S panel candidate from stock DTBO (panel ID 0x4A315300420202).
s += """
/ {
	display_panel_vci: regulator-display-vci {
		compatible = "regulator-fixed";
		regulator-name = "display_panel_vci";
		regulator-min-microvolt = <3000000>;
		regulator-max-microvolt = <3000000>;
		regulator-enable-ramp-delay = <233>;
		regulator-boot-on;
		enable-active-high;
		gpio = <&tlmm 71 GPIO_ACTIVE_HIGH>;
	};
};

&dispcc {
	status = "okay";
};

&mdss {
	status = "okay";
};

&dsi0 {
	status = "okay";
	power-domains = <&dispcc MDSS_GDSC>;
	vdda-supply = <&vreg_l9a_1p2>;

	ports {
		port@1 {
			dsi0_out: endpoint {
				remote-endpoint = <&j1s_in>;
			};
		};
	};

	panel@0 {
		j1s_panel: panel@0 {
			compatible = "xiaomi,cmi-j1s-42-02-02";
			reg = <0>;
			mi,panel-id = /bits/ 64 <0x4A315300420202>;
			reset-gpios = <&tlmm 12 GPIO_ACTIVE_HIGH>;
			te-gpios = <&tlmm 66 GPIO_ACTIVE_HIGH>;
			vddio-supply = <&vreg_l14a_1p8>;
			vci-supply = <&display_panel_vci>;

			port {
				j1s_in: endpoint {
					remote-endpoint = <&dsi0_out>;
				};
			};
		};
	};
};

&dsi0_phy {
	status = "okay";
	power-domains = <&dispcc MDSS_GDSC>;
	vdda-supply = <&vreg_l9a_1p2>;
	vdds-supply = <&vreg_l5a_0p875>;
};
"""
# This is an experimental panel candidate: its command table is inherited from the CAS J1S port and needs CMI hardware validation.
s = s.replace('/dts-v1/;', '/dts-v1/;\n\n#include <dt-bindings/gpio/gpio.h>', 1)
Path("arch/arm64/boot/dts/qcom/cmi-5.15.dts").write_text(s)
PY
grep -q 'cmi-5.15.dtb' arch/arm64/boot/dts/qcom/Makefile || \
  printf '\ndtb-$(CONFIG_ARCH_QCOM) += cmi-5.15.dtb\n' >> arch/arm64/boot/dts/qcom/Makefile

make ARCH=arm64 defconfig
scripts/config --enable ARCH_QCOM
make ARCH=arm64 olddefconfig
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j2 dtbs

test -s arch/arm64/boot/dts/qcom/cmi-5.15.dtb
dtc -I dtb -O dts arch/arm64/boot/dts/qcom/cmi-5.15.dtb > cmi-5.15-built.dts
grep -q 'Xiaomi Mi 10 Pro (cmi)' cmi-5.15-built.dts
grep -q 'xiaomi,cmi' cmi-5.15-built.dts
mkdir -p ../../out
cp arch/arm64/boot/dts/qcom/cmi-5.15.dtb ../../out/
cp arch/arm64/boot/dts/qcom/cmi-5.15.dts ../../out/
cp cmi-5.15-built.dts ../../out/
sha256sum ../../out/cmi-5.15.dtb | tee ../../out/SHA256SUMS.txt
