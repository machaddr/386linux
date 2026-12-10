#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
export LC_ALL=C

archive=false
if [[ ${1:-} == --source-archive ]]; then
    archive=true
    shift
fi
if (( $# != 2 )); then
    echo "Usage: $0 [--source-archive] CLEAN_LINUX_TREE OUTPUT_DIRECTORY" >&2
    exit 2
fi
project=$(cd "$(dirname "$0")/.." && pwd -P)
source_tree=$(realpath -e "$1")
mkdir -p "$2"
output=$(realpath -e "$2")
case "$output/" in
    "$source_tree/"*) echo "Choose an output directory outside the source tree" >&2; exit 2 ;;
esac
[[ -f "$source_tree/arch/x86/Kconfig" && -f "$source_tree/Makefile" ]] ||
    { echo "Missing Linux x86 source files in $source_tree" >&2; exit 2; }

# A published build consists of the kernel, its exact config, and matching
# modules. Publish all three by changing one relative symlink.
exec 9>"$output/.build.lock"
flock 9
for alias in bzImage config modules; do
    if [[ -e "$output/$alias" || -L "$output/$alias" ]]; then
        [[ $(readlink "$output/$alias") == "current/$alias" ]] ||
            { echo "Output path already in use: $output/$alias" >&2; exit 1; }
    fi
done
work=$(mktemp -d "$output/.kernel-work.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/source" "$work/object" "$work/result/modules"
(cd "$source_tree" && tar --exclude='./.git' -cf - .) | tar -C "$work/source" -xf -
git init -q "$work/source"
for patch in "$project"/kernel/patches/*.patch; do
    git -C "$work/source" apply --whitespace=nowarn "$patch"
done

if [[ $archive == true ]]; then
    release=$(make -s --no-print-directory -C "$work/source" kernelversion)
    name="linux-$release-386linux"
    mv -- "$work/source" "$work/$name"
    cp -- "$project/kernel/configs/.config" "$work/$name/.config"
    tar -C "$work" --exclude="$name/.git" --sort=name --mtime="@${SOURCE_DATE_EPOCH:-0}" \
        --owner=0 --group=0 --numeric-owner -cf - "$name" |
        xz -2 -T2 > "$work/$name.tar.xz"
    mv -f -- "$work/$name.tar.xz" "$output/$name.tar.xz"
    echo "Prepared $output/$name.tar.xz"
    exit 0
fi

cp -- "$project/kernel/configs/.config" "$work/object/.config"
export KBUILD_BUILD_USER=386linux KBUILD_BUILD_HOST=builder KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP
KBUILD_BUILD_TIMESTAMP=$(date -u -d "@${SOURCE_DATE_EPOCH:-0}" '+%Y-%m-%d %H:%M:%S UTC')
kmake=(make -C "$work/source" "O=$work/object" ARCH=i386 LOCALVERSION=)
"${kmake[@]}" olddefconfig
config="$work/object/.config"
for option in M386 CC_OPTIMIZE_FOR_SIZE MATH_EMULATION FILE_LOCKING FHANDLE INOTIFY_USER FUTEX COMPAT_32BIT_TIME EXT4_FS VFAT_FS ATA_PIIX PATA_LEGACY SERIAL_8250_CONSOLE MODULES FIRMWARE_MEMMAP PREEMPT_NONE HZ_100 SLUB_TINY; do
    grep -qx "CONFIG_$option=y" "$config" ||
        { echo "Missing required built-in CONFIG_$option" >&2; exit 1; }
done
for option in SMP X86_GENERIC X86_PAE X86_CX8 X86_TSC X86_REQUIRED_FEATURE_FPU X86_REQUIRED_FEATURE_CX8; do
    if grep -qx "CONFIG_$option=y" "$config"; then
        echo "Unexpected architecture requirement CONFIG_$option" >&2; exit 1
    fi
done
"${kmake[@]}" -j"${JOBS:-4}" bzImage modules
release=$("${kmake[@]}" -s --no-print-directory kernelrelease)
"${kmake[@]}" "INSTALL_MOD_PATH=$work/result/modules" INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
moddir="$work/result/modules/lib/modules/$release"
rm -f -- "$moddir/build" "$moddir/source"
depmod -b "$work/result/modules" -F "$work/object/System.map" "$release"
cp -- "$work/object/arch/x86/boot/bzImage" "$work/result/bzImage"
cp -- "$config" "$work/result/config"
{
    printf 'Release: %s\n' "$release"
    printf 'Compressed image bytes: %s\n' "$(stat -c %s "$work/result/bzImage")"
    size "$work/object/vmlinux"
    grep -E '^CONFIG_(CC_VERSION_TEXT|CC_OPTIMIZE_FOR_SIZE|M386|X86_L1_CACHE_SHIFT|HZ|PREEMPT_NONE|SLUB_TINY)=' "$config"
    (cd "$project"; sha256sum kernel/patches/*.patch)
} > "$work/result/build-info.txt"

mkdir -p "$output/releases"
generation=$(mktemp -d "$output/releases/$release.XXXXXXXX")
mv -T -- "$work/result" "$generation"
for alias in bzImage config modules; do
    [[ -L "$output/$alias" ]] || ln -s "current/$alias" "$output/$alias"
done
ln -s "releases/$(basename "$generation")" "$work/current"
mv -Tf -- "$work/current" "$output/current"
echo "Built $release in $output/current"
