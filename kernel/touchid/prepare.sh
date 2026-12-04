#!/usr/bin/bash
set -euo pipefail

source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
setup_dir=$source_dir/../../t2-touchid-unlock
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT

# Use the same upstream revision and patch as the recovery userspace tools.
commit=$(sed -nE 's/^%global commit ([0-9a-f]{40})$/\1/p' "$setup_dir/t2-touchid-unlock.spec")
[[ $commit =~ ^[0-9a-f]{40}$ ]]
curl -fsSL --retry 3 --max-time 90 "https://github.com/jmurth1234/t2-touchid-linux/archive/$commit.tar.gz" \
    -o "$work/source.tar.gz"
mkdir "$work/upstream"
tar -xf "$work/source.tar.gz" -C "$work/upstream" --strip-components=1
git -C "$work/upstream" apply "$setup_dir/active-trial.patch"

module_dir=$work/drivers/misc/t2-touchid
mkdir -p "$module_dir"
cp "$source_dir"/{Kconfig,Makefile} \
    "$work"/upstream/src/{t2_sep_transport.c,t2_sep_transport_uapi.h,t2_acm_lifecycle.h,t2_aks_protocol.h} \
    "$module_dir/"
tar -cf t2-touchid-recovery.tar -C "$work" drivers

python3 - <<'PY'
from pathlib import Path

spec = Path("kernel.spec")
text = spec.read_text()
source = "Patch1: patch-%{patchversion}-redhat.patch\n"
prep = "# Any further pre-build tree manipulations happen here.\n"
kernel_requires = "Requires: %{name}-modules-core-uname-r = %{KVERREL}\n"
provides = "Provides: %{name}%{?1:-%{1}}-modules-core-uname-r = %{KVERREL}%{uname_suffix %{?1}}\\\n"
file_list = '        create_module_file_list "kernel" ../modules-core.list ../kernel${Variant:+-${Variant}}-modules-core.list 1 0\n'

for marker, replacement in (
    (source, "Source3003: t2-touchid-recovery.tar\n" + source),
    (prep, prep + r"""
tar -xf %{SOURCE3003}
printf '\nsource "drivers/misc/t2-touchid/Kconfig"\n' >> drivers/misc/Kconfig
printf '\nobj-$(CONFIG_APPLE_T2_TOUCHID) += t2-touchid/\n' >> drivers/misc/Makefile
"""),
    (kernel_requires, kernel_requires + "%ifarch x86_64\n"
     "Provides: t2-touchid-recovery-driver\n%endif\n"),
    (provides, provides + "%ifarch x86_64\\\n"
     "Provides: t2-touchid-kernel-driver = %{KVERREL}%{uname_suffix %{?1}}\\\n"
     "Requires: (t2-touchid-unlock >= 0.1-14 if t2-touchid-setup)\\\n%endif\\\n"),
    (file_list, file_list + r"""
%ifarch x86_64
        grep -Eq '/drivers/misc/t2-touchid/t2_touchid_recovery\.ko(\.[a-z0-9]+)?$' \
            "../kernel${Variant:+-${Variant}}-modules-core.list" || {
            echo "Unlock Touch ID driver is missing from kernel-modules-core for $KernelVer" >&2
            exit 1
        }
%endif
"""),
):
    if text.count(marker) != 1:
        raise SystemExit(f"Expected one Fedora kernel.spec marker: {marker.strip()}")
    text = text.replace(marker, replacement)
spec.write_text(text)
PY
