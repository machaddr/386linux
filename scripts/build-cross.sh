#!/usr/bin/env bash
# Bootstrap binutils, GCC, GNU libc and the target runtimes from source.
main() {
set -euo pipefail
export LC_ALL=C
[[ $# == 2 ]] || { echo "Usage: $0 CLEAN_KERNEL_SOURCE SDK_DIRECTORY" >&2; exit 2; }
project=$(cd "$(dirname "$0")/.." && pwd -P)
source "$project/scripts/target-flags.sh"
linux=$(realpath -e -- "$1")
mkdir -p -- "$2"
sdk=$(realpath -e -- "$2")
cache=$(realpath -m -- "${USERLAND_CACHE:-$project/build/downloads}")
target=i386-linux-gnu
jobs=${JOBS:-3}
# Never reuse target objects configured with a different policy or port.
# Make does not otherwise notice changes to CFLAGS_FOR_TARGET.
key=$({
    (cd "$project"; sha256sum scripts/build-cross.sh scripts/build-glibc.sh scripts/install-utf8-locale.sh scripts/target-flags.sh \
        scripts/install-kernel-headers.sh kernel/patches/*.patch \
        toolchain/* userland/patches/libatomic-*.patch userland/archive.pl
        perl userland/archive.pl manifest binutils gcc glibc)
    printf '%s\n' "${CFLAGS_FOR_HOST:--O1 -g0}" "${CXXFLAGS_FOR_HOST:--O1 -g0}"
    sha256sum "$linux/Makefile"
} | sha256sum | cut -d' ' -f1)
work="$sdk/build-tools/$key"
mkdir -p "$work" "$sdk/sysroot/usr"
exec 9>"$work/.lock"; flock 9
export PATH="$sdk/bin:$PATH"
perl "$project/userland/archive.pl" fetch "$cache" gcc binutils
archive_for() {
    perl "$project/userland/archive.pl" manifest "$1" |
        awk -F '\t' '{n=split($4,a,"/"); print a[n]}'
}
export CFLAGS_FOR_TARGET="$TARGET_CFLAGS -fno-link-libatomic"
export CXXFLAGS_FOR_TARGET="$CFLAGS_FOR_TARGET"
export LDFLAGS_FOR_TARGET="$TARGET_LDFLAGS"
export CFLAGS="${CFLAGS_FOR_HOST:--O1 -g0}"
export CXXFLAGS="${CXXFLAGS_FOR_HOST:--O1 -g0}"
bash "$project/scripts/install-kernel-headers.sh" "$linux" "$work/headers" "$sdk/sysroot"
for pkg in binutils gcc; do
    archive=$(archive_for "$pkg")
    version_dir=${archive%.tar.*}
    src="$work/$version_dir"
    build="$work/$version_dir-build"
    if [[ ! -d $src ]]; then
        temp=$(mktemp -d "$work/.extract.XXXXXXXX")
        tar xf "$cache/$archive" -C "$temp"
        mv "$temp/$version_dir" "$src"
        rmdir "$temp"
        if [[ $pkg == gcc ]]; then
            for atomic_patch in "$project"/userland/patches/libatomic-*.patch; do
                (cd "$src"; patch -p0 --batch --forward <"$atomic_patch")
            done
            install -m 0644 "$project/toolchain/cas-i386.h" \
                "$src/libatomic/config/x86/386linux-cas.h"
        fi
    fi
    mkdir -p "$build"; cd "$build"
    options=(--prefix="$sdk" --target="$target" --with-sysroot="$sdk/sysroot"
             --disable-nls --disable-werror --disable-multilib --disable-gprofng)
    if [[ $pkg == gcc ]]; then
        options+=(--enable-languages=c,c++ --disable-bootstrap --with-arch=i386
                  --with-tune=i386 --disable-cet --disable-libsanitizer --disable-libvtv
                  --disable-libmpx --disable-libquadmath --disable-libgomp --disable-libssp
                  --disable-default-pie --disable-default-ssp --enable-initfini-array)
    fi
    [[ -f Makefile ]] || "$src/configure" "${options[@]}"
    if [[ $pkg == gcc ]]; then
        make -j"$jobs" all-gcc
        make install-gcc
    else
        make -j"$jobs"
        make install
    fi
done

# GCC's generic runtime needs libc headers. GNU libc itself links against
# libgcc.a. Build the headers, then the static runtime, then libc's real DSOs.
gcc_build="$build"
bash "$project/scripts/build-glibc.sh" --bootstrap-headers "$linux" "$sdk"
gcc_dir="$sdk/lib/gcc/$target/$("$target-gcc" -dumpfullversion)"
# GCC found no target libc when its C front end was first configured. Use
# the hosted limits.h recipe from gcc/Makefile.in now that libc headers exist.
cat "$src/gcc"/{limitx.h,glimits.h,limity.h} > "$gcc_build/gcc/include/limits.h.new"
mv "$gcc_build/gcc/include/limits.h.new" "$gcc_build/gcc/include/limits.h"
install -m644 "$gcc_build/gcc/include/limits.h" "$gcc_dir/include/limits.h"
make -j"$jobs" -C "$gcc_build" configure-target-libgcc
static_files=(libgcc.a crtbegin.o crtend.o crtbeginS.o crtendS.o crtbeginT.o)
make -j"$jobs" -C "$gcc_build/$target/libgcc" "${static_files[@]}"
for file in "${static_files[@]}"; do
    install -m644 "$gcc_build/$target/libgcc/$file" "$gcc_dir/$file"
done
bash "$project/scripts/build-glibc.sh" "$linux" "$sdk"

# GCC passes -lgcc_s_asneeded and -latomic_asneeded by default on this
# release. Their provider directories are installed along with the runtimes.
# The 386 CAS helpers also satisfy compiler-emitted inline-width atomics.
"$target-gcc" -dumpspecs | awk '
    { print }
    /^\*libgcc:$/ {
        getline
        if (index($0, "lib386atomic.a") == 0) $0 = $0 " %R/usr/lib/lib386atomic.a"
        print
    }
' > "$gcc_dir/specs.new"
mv "$gcc_dir/specs.new" "$gcc_dir/specs"
install -m644 "$gcc_dir/specs" "$gcc_build/gcc/specs"
for library in libgcc libatomic; do
    make -j"$jobs" -C "$gcc_build" "all-target-$library"
    make -C "$gcc_build" "install-target-$library"
done
# libstdc++ links its DSO with -nostdlib. Its relaxed fetch-add calls must
# resolve inside the DSO, including when a C program later opens it with dlopen.
make -j"$jobs" -C "$gcc_build" all-target-libstdc++-v3
# The libstdc++ recursive makefiles clear MAKEOVERRIDES. Supply LIBS on
# the final DSO link itself. GNU make -W forces that link on incremental builds.
make -C "$gcc_build/$target/libstdc++-v3/src" \
    -W ../src/c++23/libmodulesconvenience.la "LIBS=$sdk/sysroot/usr/lib/lib386atomic.a" libstdc++.la
make -C "$gcc_build" install-target-libstdc++-v3

# The SDK and a deployed /lib use the same upstream GCC shared objects. The
# GCC tree keeps its developer link scripts and unversioned linker symlinks.
for stem in libgcc_s libatomic libstdc++; do
    soname=$(find "$sdk/$target/lib" -maxdepth 1 -name "$stem.so.[0-9]" -print -quit)
    [[ -n $soname ]] || { echo "Missing $stem shared runtime in $sdk/$target/lib" >&2; exit 1; }
    install -m755 "$(realpath -e "$soname")" "$sdk/sysroot/lib/$(basename "$soname")"
done
TOOLCHAIN="$sdk" perl "$project/tests/sdk-link.t"
TOOLCHAIN="$sdk" perl "$project/tests/sdk-runtimes.t"
TOOLCHAIN="$sdk" perl "$project/tests/target-flags.t"
echo "GNU C and C++ cross toolchain with original-386 target libraries installed in $sdk"
}

{ main "$@"; exit; }
