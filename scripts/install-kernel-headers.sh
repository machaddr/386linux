#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Export sanitized UAPI headers, including the public part of the CPU port.
set -euo pipefail
export LC_ALL=C
[[ $# == 3 ]] || { echo "Usage: $0 CLEAN_LINUX_TREE WORK_DIRECTORY SYSROOT" >&2; exit 2; }
project=$(cd "$(dirname "$0")/.." && pwd -P)
linux=$(realpath -e -- "$1")
mkdir -p -- "$2" "$3/usr"
work=$(realpath -e -- "$2")
sysroot=$(realpath -e -- "$3")
exec 7>"$sysroot/.headers.lock"
flock 7
make -s -j"${JOBS:-3}" -C "$linux" ARCH=i386 "O=$work/object" \
    "INSTALL_HDR_PATH=$sysroot/usr" headers_install

# headers_install above handles generated and generic headers. Apply the
# architecture's UAPI patches before using upstream's sanitizer again. Never
# patch the shared upstream tree or apply source diffs to sanitized headers.
stage=$(mktemp -d "$work/.uapi.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/arch/x86/include"
cp -a "$linux/arch/x86/include/uapi" "$stage/arch/x86/include/"
for patch in "$project"/kernel/patches/*.patch; do
    git -C "$stage" apply --include='arch/x86/include/uapi/*' "$patch"
done
cd "$work/object"
while IFS= read -r -d '' header; do
    relative=${header#"$stage/arch/x86/include/uapi/"}
    mkdir -p -- "$(dirname "$sysroot/usr/include/$relative")"
    bash "$linux/scripts/headers_install.sh" "$header" "$sysroot/usr/include/$relative"
done < <(find "$stage/arch/x86/include/uapi" -type f -name '*.h' -print0)
