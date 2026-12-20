#!/usr/bin/env bash
set -euo pipefail

TARGET_REPO="ClEirayiya/MI10U_5.15"
TARGET_REF="630f471da31de581bc8651b90088ee3e6fd214207f7c06e053ef82edb27d1c3d"
DONOR_REPO="CLCWP/new_kernel_sm8250_mod"

mkdir -p work
curl -fL --retry 5 "https://codeload.github.com/\${TARGET_REPO}/zip/\${TARGET_REF}" -o work/target.zip
unzip -q work/target.zip -d work/target-unpacked
mv "$(find work/target-unpacked -mindepth 1 -maxdepth 1 -type d | head -1)" work/target
git clone --depth=1 "https://github.com/\${DONOR_REPO}.git" work/donor

export TARGET_REPO TARGET_REF DONOR_REPO
python3 - <<'PY'
from pathlib import Path
import re, os

target_repo = os.environ["TARGET_REPO"]
target_ref = os.environ["TARGET_REF"]
donor_repo = os.environ["DONOR_REPO"]
donor = Path("work/donor")
target = Path("work/target")
donor_qcom = donor / "arch/arm64/boot/dts/vendor/qcom"
target_qcom = target / "arch/arm64/boot/dts/qcom"

roots = [
    donor_qcom / "cmi-sm8250-overlay.dts",
    donor_qcom / "cmi-sm8250.dtsi",
    donor_qcom / "cmi-pinctrl.dtsi",
    donor_qcom / "cmi-sm8250-camera-sensor-mtp.dtsi",
    donor_qcom / "cmi-audio-overlay.dtsi",
]
include_re = re.compile(r'^\s*#include\s+"([^"]+)"', re.M)
def resolve_include(parent, name):
    p = parent / name
    if p.exists(): return p
    candidates = list(donor_qcom.rglob(Path(name).name))
    return candidates[0] if candidates else None

seen=set()
def visit(p):
    if not p or not p.exists() or p in seen: return
    seen.add(p)
    txt=p.read_text(errors="ignore")
    for name in include_re.findall(txt):
        q=resolve_include(p.parent,name)
        if q: visit(q)

for p in roots: visit(p)

def source_files(root):
    return [p for p in root.rglob("*") if p.suffix in (".dts",".dtsi")]

donor_files=source_files(donor_qcom)
target_files=source_files(target_qcom)
def labels(files):
    found=set()
    for p in files:
        t=p.read_text(errors="ignore")
        found.update(re.findall(r'(?m)([A-Za-z_][A-Za-z0-9_]*):\s*(?:[A-Za-z0-9_#,+.-]+\s*)?\{',t))
    return found

donor_labels=labels(donor_files)
target_labels=labels(target_files)
refs=set()
for p in seen:
    t=p.read_text(errors="ignore")
    refs.update(re.findall(r'&([A-Za-z_][A-Za-z0-9_]*)',t))
missing=sorted(refs-target_labels)
covered=sorted(refs & target_labels)

out=[]
out += ["# CMI 5.15 DTS dependency audit","",
        f"- Target: {target_repo} @ {target_ref}",
        "- Target kernel: 5.15.195",
        f"- Donor: {donor_repo} (Linux 4.19.325)",
        f"- CMI DTS roots visited: {len(roots)}",
        f"- Donor include closure files found: {len(seen)}",
        f"- Target Qualcomm DTS/DTSI files scanned: {len(target_files)}",
        f"- Donor Qualcomm labels discovered: {len(donor_labels)}",
        f"- External label references in CMI include closure: {len(refs)}",
        f"- References already defined in target tree: {len(covered)}",
        f"- References not defined in target tree: {len(missing)}","",
        "## Missing labels (need mainline equivalent or explicit port)",
        ""]
out += [f"- \`&{x}\`" for x in missing]
out += ["","## Existing labels reused from target tree",""]
out += [f"- \`&{x}\`" for x in covered]
out += ["","## Interpretation",
        "This is a static label-dependency comparison, not proof of electrical or driver compatibility.",
        "The downstream CMI overlay is written against a vendor 4.19 SM8250 device-tree hierarchy. Missing labels must be mapped to the 5.15 mainline SM8250/PMIC/SDE nodes before a standalone CMI DTS can be compiled.",
        "Do not apply the vendor overlay to the mainline CAS tree unchanged. No boot image or DTBO is produced."]
Path("CMI-5.15-DTS-DEPENDENCY-AUDIT.md").write_text("\n".join(out)+"\n")
print("\n".join(out))
PY
