#!/usr/bin/env bash
# Install bootstrap headers or the complete GNU C library with a target compiler.
main() {
set -euo pipefail
export LC_ALL=C
mode=libc
if [[ ${1:-} == --bootstrap-headers ]]; then mode=headers; shift; fi
[[ $# == 2 ]] || { echo "Usage: $0 [--bootstrap-headers] LINUX_SOURCE SDK_DIRECTORY" >&2; exit 2; }
project=$(cd "$(dirname "$0")/.." && pwd -P)
source "$project/scripts/target-flags.sh"
linux=$(realpath -e -- "$1")
sdk=$(realpath -e -- "$2")
sysroot="$sdk/sysroot"
work="$sdk/build-glibc"
cache=$(realpath -m -- "${USERLAND_CACHE:-$project/build/downloads}")
jobs=${JOBS:-4}
target=i386-linux-gnu
export PATH="$sdk/bin:$PATH"
cc="$sdk/bin/$target-gcc"
[[ -x $cc && $("$cc" -dumpmachine) == $target ]] || {
    echo "Build the project's GNU cross compiler in $sdk first (make sdk)." >&2
    exit 1
}
mkdir -p "$work" "$sysroot/usr/lib"
exec 8>"$work/.lock"
flock 8
perl "$project/userland/archive.pl" fetch "$cache" glibc
read -r version digest url < <(perl "$project/userland/archive.pl" manifest |
    awk -F '\t' '$1=="glibc" { print $2, $3, $4 }')
inputs=$(cd "$project" && sha256sum toolchain/glibc*.patch toolchain/atomic* \
    scripts/build-glibc.sh scripts/target-flags.sh scripts/install-kernel-headers.sh kernel/patches/*.patch)
libgcc=$("$cc" -print-libgcc-file-name)
runtime_id=headers
if [[ $mode == libc ]]; then
    [[ $libgcc == "$sdk/"* && -s $libgcc ]] || {
        echo "Missing the SDK's source-built target libgcc archive ($libgcc)." >&2; exit 1;
    }
    runtime_id=$(sha256sum "$libgcc")
fi
key=$(printf '%s\n' "$digest" "$inputs" "$mode" "$runtime_id" "$("$cc" -dumpfullversion)" \
    "$(sha256sum "$linux/Makefile")" | sha256sum | cut -d' ' -f1)
state="$work/$key"
src="$state/glibc-$version"
obj="$state/obj"
mkdir -p "$obj"
if [[ ! -d $src ]]; then
    stage=$(mktemp -d "$state/.extract.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    tar -xf "$cache/${url##*/}" -C "$stage"
    for patch in "$project"/toolchain/glibc*.patch; do
        git -C "$stage/glibc-$version" apply "$patch"
    done
    mv "$stage/glibc-$version" "$src"
    rmdir "$stage"
    trap - EXIT
fi
bash "$project/scripts/install-kernel-headers.sh" "$linux" "$work/uapi" "$sysroot"
cd "$obj"
# The initial libc and its own build tools link before libgcc_s, libatomic
# and libstdc++ exist. Select the source-built static compiler archive here.
cat > "$state/bootstrap.specs" <<'SPECS'
*libgcc:
-lgcc
SPECS
cc_build="$cc -fno-link-libatomic -specs=$state/bootstrap.specs"
if [[ ! -f Makefile ]]; then
    CC="$cc_build" CXX=false CFLAGS="$TARGET_CFLAGS" \
        "$src/configure" --build="$("$src/scripts/config.guess")" --host="$target" \
        --prefix=/usr --with-headers="$sysroot/usr/include" --enable-kernel=4.19 \
        --disable-multi-arch --disable-werror --disable-profile --disable-cet --disable-fortify-source
fi
printf '%s\n' 'override CXX =' > configparms
if [[ $mode == headers ]]; then
    make -j"$jobs" install-headers "DESTDIR=$sysroot"
    if [[ ! -e $sysroot/usr/include/gnu/stubs.h ]]; then
        install -D -m644 "$src/include/gnu/stubs.h" "$sysroot/usr/include/gnu/stubs.h"
    fi
    exit 0
fi
"$cc" $TARGET_CFLAGS -fPIC -ffreestanding -fno-stack-protector \
    -fcf-protection=none -fvisibility=hidden -c "$project/toolchain/atomic-i386.c" -o "$state/atomic.o"
"$target-ar" rcs "$state/lib386atomic.a" "$state/atomic.o"
atomics="$sysroot/usr/lib/lib386atomic.a"
install -m644 "$state/lib386atomic.a" "$atomics"
printf 'override gnulib-arch = %s\noverride static-gnulib-arch = %s\noverride libgcc-name = %s %s\n' \
    "$atomics" "$atomics" "$libgcc" "$atomics" >> configparms
# Separate recursive "lib" and "others" invocations. Both can otherwise
# rebuild libc_pic.os concurrently on a fresh parallel build.
make -j"$jobs" lib
make -j"$jobs" others
make -j"$jobs" install "DESTDIR=$sysroot"
bash "$project/scripts/install-utf8-locale.sh" "$sysroot" "$src/localedata"
printf '%s\n' "GNU libc $version" "i386 compiler $cc" "target libgcc $libgcc" > "$sdk/glibc-build.txt"
printf 'CFLAGS=%s\nLDFLAGS_FOR_TARGET=%s\n' "$TARGET_CFLAGS" "$TARGET_LDFLAGS" > "$sdk/target-flags.txt"
echo "GNU libc $version installed in $sysroot"
}

{ main "$@"; exit; }
