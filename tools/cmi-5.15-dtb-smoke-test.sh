#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(pwd)"
OUT_DIR="$REPO_ROOT/out"
mkdir -p "$OUT_DIR"

TARGET_REPO="ClEirayiya/MI10U_5.15"
TARGET_REF="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"

if [ -n "${KERNEL_SRC:-}" ] && [ -d "$KERNEL_SRC" ]; then
  KERNEL_DIR="$(cd "$KERNEL_SRC" && pwd)"
else
  mkdir -p work
  # Rebuild the CMI board-ID and hall-switch scaffold from the pinned 5.15 base.
  curl -fL --retry 5 "https://codeload.github.com/${TARGET_REPO}/zip/${TARGET_REF}" -o work/target.zip
  unzip -q work/target.zip -d work/target-unpacked
  mv "$(find work/target-unpacked -mindepth 1 -maxdepth 1 -type d | head -1)" work/kernel
  KERNEL_DIR="$(cd work/kernel && pwd)"
fi
cd "$KERNEL_DIR"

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
s += """
/* CMI fuel gauge on QUP SE15; the 5.15 tree has native ti,bq27z561 support. */
&i2c15 {
	status = "okay";

	bq27z561@55 {
		compatible = "ti,bq27z561";
		reg = <0x55>;
		bq,charge-full-design = <4500000>;
		bq,recharge-voltage = <4380>;
		status = "okay";
	};
};
"""
s += """
/* CMI uses the primary USB-C controller in OTG / USB2-only mode. */
&usb_1 {
	status = "okay";
};

&usb_1_dwc3 {
	status = "okay";
	dr_mode = "otg";
	maximum-speed = "high-speed";
};

&usb_1_hsphy {
	status = "okay";
};

&usb_1_qmpphy {
	status = "disabled";
};

&usb_2 {
	status = "disabled";
};

&usb_2_hsphy {
	status = "disabled";
};

&usb_2_qmpphy {
	status = "disabled";
};
"""
# CMI stock touch controller: ST FTS at QUP SE13, address 0x49.
s += """
/ {
	touch_vddio_vreg: regulator-touch-vddio {
		compatible = "regulator-fixed";
		regulator-name = "disp_vddio_vreg";
		regulator-min-microvolt = <3300000>;
		regulator-max-microvolt = <3300000>;
		enable-active-high;
		gpio = <&tlmm 69 GPIO_ACTIVE_HIGH>;
	};
};

/* pm8150a_l1 (vendor ldoc1, 1.8 V) maps to mainline vreg_l1c_1p8. */
&i2c13 {
	status = "disabled";
};

/* The CMI FTS V521 is on GPIO36/37; use the firmware-safe GPIO bit-bang path. */
&tlmm {
	cmi_fts_bus_active: cmi-fts-bus-active-state {
		pins = "gpio36", "gpio37";
		function = "gpio";
		drive-strength = <2>;
		bias-pull-up;
		input-enable;
	};

	cmi_fts_int_active: cmi-fts-int-active-state {
		pins = "gpio39";
		function = "gpio";
		drive-strength = <2>;
		bias-pull-up;
		input-enable;
	};

	cmi_fts_reset_active: cmi-fts-reset-active-state {
		pins = "gpio38";
		function = "gpio";
		drive-strength = <2>;
		bias-pull-up;
	};
};

/ {
	cmi_fts_touchscreen: touchscreen {
		compatible = "xiaomi,cmi-st-fts";
		i2c-address = <0x49>;
		sda-gpios = <&tlmm 36 GPIO_ACTIVE_HIGH>;
		scl-gpios = <&tlmm 37 GPIO_ACTIVE_HIGH>;
		reset-gpios = <&tlmm 38 GPIO_ACTIVE_HIGH>;
		interrupt-parent = <&tlmm>;
		interrupts = <39 8>; /* IRQ_TYPE_LEVEL_LOW */
		avdd-supply = <&touch_vddio_vreg>;
		vdd-supply = <&vreg_l1c_1p8>;
		touchscreen-size-x = <1080>;
		touchscreen-size-y = <2340>;
		pinctrl-names = "default";
		pinctrl-0 = <&cmi_fts_bus_active &cmi_fts_int_active &cmi_fts_reset_active>;
		status = "okay";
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

&dsi0_phy {
	status = "okay";
	power-domains = <&dispcc MDSS_GDSC>;
	vdda-supply = <&vreg_l9a_1p2>;
	vdds-supply = <&vreg_l5a_0p875>;
};
"""
# The J1S command table is reconstructed from the CMI stock DTBO; the 5.15 MSM host lacks DSC support, so display still needs hardware validation.
s = s.replace('/dts-v1/;', '/dts-v1/;\n\n#include <dt-bindings/gpio/gpio.h>', 1)
Path("arch/arm64/boot/dts/qcom/cmi-5.15.dts").write_text(s)
PY
grep -q 'cmi-5.15.dtb' arch/arm64/boot/dts/qcom/Makefile || \
  printf '\ndtb-$(CONFIG_ARCH_QCOM) += cmi-5.15.dtb\n' >> arch/arm64/boot/dts/qcom/Makefile

if [ "${SKIP_DTB_MAKE:-0}" != "1" ]; then
  make ARCH=arm64 defconfig
  scripts/config --enable ARCH_QCOM
  make ARCH=arm64 olddefconfig
  make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j2 dtbs
  test -s arch/arm64/boot/dts/qcom/cmi-5.15.dtb
  dtc -I dtb -O dts arch/arm64/boot/dts/qcom/cmi-5.15.dtb > cmi-5.15-built.dts
fi

# Build a second copy with dtc -@ so the CMI stock DTBO can resolve __symbols__.
KSRC="$(pwd)"
cd arch/arm64/boot/dts/qcom
gcc -E -P -x assembler-with-cpp -nostdinc -undef -D__DTS__ \
  -I "$KSRC/include" -I . -o "$OUT_DIR/cmi-5.15.pp" cmi-5.15.dts
dtc -@ -I dts -O dtb -o "$OUT_DIR/cmi-5.15-sym.dtb" "$OUT_DIR/cmi-5.15.pp"
fdtget -t s "$OUT_DIR/cmi-5.15-sym.dtb" /__symbols__ i2c13 >/dev/null
fdtget -t s "$OUT_DIR/cmi-5.15-sym.dtb" /__symbols__ dsi0 >/dev/null
if [ "${SKIP_DTB_MAKE:-0}" = "1" ]; then
  dtc -I dtb -O dts "$OUT_DIR/cmi-5.15-sym.dtb" > "$OUT_DIR/cmi-5.15-built.dts"
fi
cd "$KSRC"
grep -q 'Xiaomi Mi 10 Pro (cmi)' "$OUT_DIR/cmi-5.15-built.dts"
grep -q 'xiaomi,cmi' "$OUT_DIR/cmi-5.15-built.dts"
cp arch/arm64/boot/dts/qcom/cmi-5.15.dts "$OUT_DIR/"
if [ -s arch/arm64/boot/dts/qcom/cmi-5.15.dtb ]; then
  cp arch/arm64/boot/dts/qcom/cmi-5.15.dtb "$OUT_DIR/"
fi
if [ -s cmi-5.15-built.dts ]; then
  cp cmi-5.15-built.dts "$OUT_DIR/"
fi
if [ -s "$OUT_DIR/cmi-5.15.dtb" ]; then
  sha256sum "$OUT_DIR/cmi-5.15.dtb" | tee "$OUT_DIR/SHA256SUMS.txt"
else
  : > "$OUT_DIR/SHA256SUMS.txt"
fi
sha256sum "$OUT_DIR/cmi-5.15-sym.dtb" | tee -a "$OUT_DIR/SHA256SUMS.txt"
