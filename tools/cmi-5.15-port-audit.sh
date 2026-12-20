#!/usr/bin/env bash
set -euo pipefail

CMI_REPO="atomsand/android_kernel_xiaomi_sm8250"
CMI_REF="8c1b196226acd6943c4db3e9870ca27ee2f6feda"
TARGET_REPO="ClEirayiya/MI10U_5.15"
TARGET_REF="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"

mkdir -p work out
curl -fL --retry 5 "https://codeload.github.com/${CMI_REPO}/zip/${CMI_REF}" -o work/cmi-vendor.zip
curl -fL --retry 5 "https://codeload.github.com/${TARGET_REPO}/zip/${TARGET_REF}" -o work/target-5.15.zip
unzip -q work/cmi-vendor.zip -d work/cmi-vendor
unzip -q work/target-5.15.zip -d work/target-5.15
CMI_ROOT="$(find work/cmi-vendor -mindepth 1 -maxdepth 1 -type d | head -1)"
TARGET_ROOT="$(find work/target-5.15 -mindepth 1 -maxdepth 1 -type d | head -1)"

python3 - "${CMI_ROOT}" "${TARGET_ROOT}" <<'PY'
from pathlib import Path
import re, sys, json

src = Path(sys.argv[1]) / "arch/arm64/boot/dts/qcom"
dst = Path(sys.argv[2]) / "arch/arm64/boot/dts/qcom"
root = "cmi-sm8250-overlay.dts"
seen, missing_src = set(), set()

def walk(name):
    if name in seen: return
    seen.add(name)
    p = src / name
    if not p.exists():
        missing_src.add(name); return
    text = p.read_text(errors="replace")
    for inc in re.findall(r'^\s*#include\s+"([^"]+)"', text, re.M):
        walk(inc)

walk(root)
vendor_text = "\n".join((src/n).read_text(errors="replace") for n in seen if (src/n).exists())
target_files = list(dst.glob("*.dts")) + list(dst.glob("*.dtsi"))
target_text = "\n".join(p.read_text(errors="replace") for p in target_files)
refs = set(re.findall(r'&([A-Za-z_][A-Za-z0-9_]*)', vendor_text))
labels_vendor = set(re.findall(r'\b([A-Za-z_][A-Za-z0-9_]*):\s*[A-Za-z_][A-Za-z0-9_,.-]*\s*(?:@|\{)', vendor_text))
labels_target = set(re.findall(r'\b([A-Za-z_][A-Za-z0-9_]*):\s*[A-Za-z_][A-Za-z0-9_,.-]*\s*(?:@|\{)', target_text))
missing_labels = sorted(refs - labels_vendor - labels_target)
missing_target_files = sorted(n for n in seen if not (dst/n).exists())
report = {
 "result": "static audit only; no kernel or DTB produced",
 "cmi_reference": "atomsand/android_kernel_xiaomi_sm8250@" + "${CMI_REF}",
 "target_base": "ClEirayiya/MI10U_5.15@" + "${TARGET_REF}",
 "vendor_kernel_version": "4.19.81",
 "target_kernel_version": "5.15.195",
 "root_dts": root,
 "vendor_dependency_file_count": len(seen),
 "missing_in_vendor_source": sorted(missing_src),
 "dependency_files_missing_from_5_15_tree": missing_target_files,
 "phandle_reference_count": len(refs),
 "unresolved_phandles_after_vendor_and_target_label_union": missing_labels[:300],
 "vendor_label_count": len(labels_vendor),
 "target_label_count": len(labels_target),
 "warning": "CMI vendor DTS is downstream 4.19 and cannot be assumed compatible with the 5.15 mainline tree. Missing labels and bindings require deliberate porting."
}
Path("out/cmi-5.15-port-audit.json").write_text(json.dumps(report, indent=2))
Path("out/cmi-5.15-port-audit.txt").write_text(
    "CMI 5.15 PORT AUDIT (NOT FLASHABLE)\n"
    f"Vendor dependency files: {len(seen)}\n"
    f"Files missing from target 5.15 tree: {len(missing_target_files)}\n"
    f"Unresolved phandle labels: {len(missing_labels)}\n\n"
    "Missing target files:\n" + "\n".join(missing_target_files) +
    "\n\nUnresolved phandles (first 300):\n" + "\n".join(missing_labels[:300]) + "\n"
)
print(Path("out/cmi-5.15-port-audit.txt").read_text())
PY
