#!/usr/bin/env bash

set -euo pipefail

git init -q t2-fedora
git -C t2-fedora remote add origin "${SOURCE_REPO:?}"
git -C t2-fedora fetch --depth=1 origin "${SOURCE_COMMIT:?}"
git -C t2-fedora checkout --detach FETCH_HEAD
git -C t2-fedora submodule update --init --recursive
cd t2-fedora/kernel
export sourcedir="${COPR_RESULTDIR:?}"
./kernel.sh
