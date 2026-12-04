#!/usr/bin/bash
set -euo pipefail

[[ ${KERNEL_RELEASE:?} =~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.t2(\.[0-9]+\.[0-9]+)?\.fc[0-9]+\.x86_64$ ]]
[[ ${T2_BUILD_REVISION:?} =~ ^[1-9][0-9]*\.[1-9][0-9]*$ ]]

output=${COPR_RESULTDIR:?}
mkdir -p "$output"
cp t2-touchid-unlock/active-trial.patch "$output/"
spec="$output/t2-touchid-kmod.spec"
sed -e "s/@KERNEL_RELEASE@/$KERNEL_RELEASE/" -e "s/@BUILD_REVISION@/$T2_BUILD_REVISION/" \
    t2-touchid-kmod/t2-touchid-kmod.spec > "$spec"
spectool -g -C "$output" "$spec"
