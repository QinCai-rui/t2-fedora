#!/usr/bin/env bash
set -euo pipefail

if [[ ${1:-} == --install-deps ]]; then
  dnf -y install gcc make flex bison openssl python3-devel elfutils-libelf-devel
fi
cd "$(dirname "${BASH_SOURCE[0]}")"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export sourcedir=$work
./kernel.sh
rpmbuild -bp --nodeps --define "_sourcedir $work" --define "_specdir $work" \
  --define "_builddir $work/build" "$work/kernel.spec"
