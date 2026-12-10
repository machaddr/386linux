#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Bash parses this function in full before any downloads or compiles start.
# A later checkout cannot shift the instruction offset of a running build.
main() {
set -euo pipefail
export LC_ALL=C
export JOBS=${JOBS:-$(nproc)}
# Large C++ translation units can exhaust RAM before all CPUs are useful.
# This limits only the recipes that opt in; JOBS still controls other builds.
host_memory_kib=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
heavy_jobs=$((host_memory_kib / 786432))
(( heavy_jobs > 0 )) || heavy_jobs=1
(( heavy_jobs <= JOBS )) || heavy_jobs=$JOBS
export HEAVY_JOBS=${HEAVY_JOBS:-$heavy_jobs}
build_main_pid=$BASHPID
exec {build_error_fd}>&2
if [[ $# != 1 || -z $1 ]]; then
    echo "Usage: TOOLCHAIN=/path/to/sdk $0 OUTPUT_ROOT" >&2
    exit 2
fi
project=$(cd "$(dirname "$0")/.." && pwd -P)
source "$project/scripts/target-flags.sh"
root=$(realpath -m -- "$1")
[[ ! -e $root && ! -L $1 ]] || { echo "Output already exists: $root" >&2; exit 2; }
mkdir -p -- "$(dirname "$root")"
sdk=$(realpath -e -- "${TOOLCHAIN:?Set TOOLCHAIN to the 386Linux SDK directory}")
target=i386-linux-gnu
export PATH="$sdk/bin:$PATH"
export CC="$sdk/bin/$target-gcc"
export CXX="$sdk/bin/$target-g++"
[[ -x $CC ]] || { echo "Missing compiler: $CC" >&2; exit 2; }
TOOLCHAIN="$sdk" perl "$project/tests/sdk-link.t"
sysroot=$("$CC" -print-sysroot)
[[ -n $sysroot && $sysroot != / ]] || sysroot="$sdk/sysroot"
libc=
for candidate in "$sysroot"/{lib,lib32,usr/lib,usr/lib32}/libc.so.6; do
    if [[ -f $candidate ]]; then libc=$candidate; break; fi
done
[[ -n $libc ]] || { echo "Missing target libc in $sysroot" >&2; exit 2; }
cache=$(realpath -m -- "${USERLAND_CACHE:-$project/build/downloads}")
lock="$project/userland/sources.lock"
declare -A archives versions digests
while IFS=$'\t' read -r name version sum url; do
    [[ -n $name && $name != \#* ]] || continue
    archives[$name]="$cache/${url##*/}"
    versions[$name]="$version"
    digests[$name]="$sum"
done < <(perl "$project/userland/archive.pl" manifest)
ordered_selection=$(perl "$project/userland/resolve-order.pl" "${USERLAND_PACKAGES:-$project/userland/packages.list}")
mapfile -t packages <<<"$ordered_selection"
(( ${#packages[@]} )) || { echo "Empty package selection" >&2; exit 1; }
for name in "${packages[@]}"; do
    case $name in
        vim-*|netrw)
            command -v vim >/dev/null 2>&1 || {
                echo "Host Vim is required to generate extension help tags" >&2
                exit 1
            }
            break
            ;;
    esac
done
requested=(glibc "${packages[@]}")
for name in "${packages[@]}"; do
    [[ -n ${archives[$name]:-} ]] || { echo "No locked source for $name" >&2; exit 1; }
    for entry in "${!archives[@]}"; do
        [[ $entry != "$name"-patch-* ]] || requested+=("$entry")
    done
done
perl "$project/userland/archive.pl" fetch "$cache" "${requested[@]}"

build=$("${HOST_CC:-cc}" -dumpmachine)
export CFLAGS="$TARGET_CFLAGS"
export CXXFLAGS="$CFLAGS"
export FORCE_UNSAFE_CONFIGURE=1
export CC_FOR_BUILD="${HOST_CC:-cc}" BUILD_CC="${HOST_CC:-cc}"
export AR="$(command -v "$target-ar" || command -v ar)"
export RANLIB="$(command -v "$target-ranlib" || command -v ranlib)"
strip=$(command -v "$target-strip" || command -v strip)
fingerprint=$({
    sha256sum "$CC" "$libc"
    # A repaired compiler runtime can have the same GCC and glibc versions.
    # Track the effective tools, startup files and libraries used by the SDK.
    for tool in cc1 cc1plus; do
        file=$("$CC" -print-prog-name="$tool")
        [[ ! -f $file ]] || sha256sum "$file"
    done
    for part in specs crtbegin.o crtend.o libgcc.a libgcc_eh.a libgcc_s.so.1 \
                libatomic.so.1 libstdc++.so.6 lib386atomic.a; do
        file=$("$CC" -print-file-name="$part")
        [[ ! -f $file ]] || sha256sum "$file"
    done
    (cd "$sysroot"; find usr/include -type f -print0 | sort -z | xargs -0r sha256sum)
    "$CC" --version
    printf '%s\n' "$sdk" "$build" "$CFLAGS" "$TARGET_LDFLAGS"
    sha256sum "$project/scripts/target-flags.sh"
} | sha256sum | cut -d' ' -f1)
work="${USERLAND_WORK:-$(dirname "$root")/.386linux-userland}/$fingerprint"
mkdir -p -- "$work"/{packages,logs,locks}
stage=$(mktemp -d -- "$(dirname "$root")/.386linux-root.XXXXXXXX")
scratch=
cleanup() {
    local status=$?
    # A failing package can run its inherited EXIT trap while stderr still
    # points at its own log. Let the parent report once to the build caller.
    [[ $BASHPID == "$build_main_pid" ]] || return "$status"
    if (( status )) && [[ -n $scratch && -f $log ]]; then
        if [[ -f $scratch/source/config.log ]]; then cp "$scratch/source/config.log" "${log%.log}.config.log"; fi
        echo "Build failed for $name. Log: $log" >&"$build_error_fd"
        tail -16 "$log" >&"$build_error_fd"
    fi
    if (( status )) && [[ ${USERLAND_KEEP_FAILED:-0} == 1 ]]; then
        echo "Retained failed filesystem: $stage" >&"$build_error_fd"
    else
        rm -rf -- "$stage"
    fi
    if [[ -n $scratch ]]; then rm -rf -- "$scratch"; fi
}
trap cleanup EXIT
mkdir -p "$stage"/{bin,sbin,dev,boot,proc,sys,tmp,root,run,var/log,etc,lib}
mkdir -p "$stage"/usr/{bin,sbin,lib,include,share/386linux}
chmod 1777 "$stage/tmp"; chmod 0700 "$stage/root"
# Install the shared objects under the SONAMEs expected by the interpreter
# even if a build host uses a separate lib32 directory in its SDK.
runtime=$(dirname "$libc")
while IFS= read -r -d '' shared; do
    soname=$(readelf -d "$shared" 2>/dev/null | sed -n 's/^.*(SONAME).*\[\([^]]*\)\].*/\1/p')
    [[ -n $soname ]] || continue
    [[ $soname != */* ]] || { echo "Invalid SONAME $soname" >&2; exit 1; }
    if [[ ! -f $stage/lib/$soname ]]; then install -m 0755 "$shared" "$stage/lib/$soname"; fi
done < <(find "$runtime" -maxdepth 1 -type f \( -name '*.so.*' -o -name '*-*.so' \) -print0)
for required in ld-linux.so.2 libc.so.6 libm.so.6; do
    [[ -f $stage/lib/$required ]] || { echo "SDK runtime is missing $required" >&2; exit 1; }
done
printf '%s\t%s\t%s\n' glibc "${versions[glibc]}" "${digests[glibc]}" >"$stage/usr/share/386linux/packages.tsv"
install -d "$stage/usr/share/doc/glibc"
tar -xf "${archives[glibc]}" -C "$stage/usr/share/doc/glibc" --strip-components=1 \
    --no-same-owner --wildcards --no-wildcards-match-slash \
    "glibc-${versions[glibc]}/COPYING*" "glibc-${versions[glibc]}/LICENSES"
for shared in libgcc_s.so.1 libstdc++.so.6; do
    candidate=$("$CC" -print-file-name="$shared")
    if [[ -f $candidate ]]; then
        candidate=$(realpath -e -- "$candidate")
        case "$candidate" in
            "$sdk/"*) install -m 0755 "$candidate" "$stage/lib/$shared" ;;
        esac
    fi
done
for data in usr/lib/gconv usr/lib/locale usr/share/i18n; do
    if [[ -d $sysroot/$data ]]; then
        mkdir -p "$stage/$(dirname "$data")"
        cp -a "$sysroot/$data" "$stage/$data"
    fi
done
for utility in usr/bin/{getconf,getent,gencat,iconv,ldd,locale,localedef,pldd} sbin/{ldconfig,sln} usr/sbin/{ldconfig,iconvconfig}; do
    if [[ -f $sysroot/$utility ]]; then
        install -Dm 0755 "$sysroot/$utility" "$stage/$utility"
    fi
done
export CPPFLAGS="-I$stage/usr/include"
export LDFLAGS="$TARGET_LDFLAGS -L$stage/usr/lib -Wl,-rpath-link,$stage/usr/lib -Wl,-rpath-link,$stage/lib"
# Libtool otherwise reads the build machine's ld.so.conf and embeds paths to
# the cross C++ runtime in installed executables. These libraries all reside
# in standard loader directories when the image boots.
export lt_cv_sys_lib_dlsearch_path_spec="/lib /usr/lib $sdk/$target/lib $stage/lib $stage/usr/lib $sysroot/lib $sysroot/usr/lib"
unset PKG_CONFIG_PATH
export PKG_CONFIG_SYSROOT_DIR="$stage"
export PKG_CONFIG_LIBDIR="$stage/usr/lib/pkgconfig:$stage/usr/share/pkgconfig"

source "$project/userland/packages.sh"

build_package() (
    set -e
    local name=$1 source=$2 payload=$3 patch_name
    cd "$source"
    for patch_name in "${patches[@]}"; do
        patch -p0 --batch --forward <"${archives[$patch_name]}"
    done
    if [[ -n $custom_builder ]]; then
        "$custom_builder" "$name" "$payload"
    else
        ./configure "${options[@]}"
        make -j"${JOBS:-2}"
        make install DESTDIR="$payload"
    fi
    local license
    for license in COPYING* LICENSE* NOTICE*; do
        if [[ -f $license ]]; then
            install -Dm 0644 "$license" "$payload/usr/share/doc/$name/$license"
        fi
    done
)

for name in "${packages[@]}"; do
    package_options "$name"
    mapfile -t release_patches < <(printf '%s\n' "${!archives[@]}" | grep "^$name-patch-" | sort)
    patches=("${release_patches[@]}")
    # Both upstream and local diffs are relative to the unpacked source root.
    # LC_ALL=C makes the package's numbered local patches apply in byte order.
    for file in "$project/userland/patches/$name"-*.patch; do
        [[ -f $file ]] || continue
        entry="local:${file##*/}"
        archives[$entry]="$file"
        digests[$entry]=$(sha256sum "$file" | cut -d' ' -f1)
        patches+=("$entry")
        install -Dm 0644 "$file" "$stage/usr/share/386linux/patches/${file##*/}"
        printf '%s  %s\n' "${digests[$entry]}" "patches/${file##*/}" \
            >>"$stage/usr/share/386linux/local-patches.sha256"
    done
    key=$({
        # Each invocation stages under a fresh mktemp directory. Its own
        # pathname does not change the configure inputs or their contents.
        printf '%s\n' "${digests[$name]}" "${options[@]//"$stage"/@STAGE@}"
        printf '%s\n' "$CFLAGS" "$CXXFLAGS" "${CPPFLAGS//"$stage"/@STAGE@}" "${LDFLAGS//"$stage"/@STAGE@}"
        printf '%s\n' "${lt_cv_sys_lib_dlsearch_path_spec//"$stage"/@STAGE@}"
        for input in "${build_inputs[@]}"; do echo "${digests[$input]}"; done
        for patch_name in "${patches[@]}"; do echo "${digests[$patch_name]}"; done
        declare -f build_package
        if [[ -n $custom_builder ]]; then declare -f "$custom_builder"; fi
        if [[ $name == vim ]]; then
            (cd "$project/userland/vim"; find . -type f -print0 | sort -z | xargs -0r sha256sum)
        fi
        if [[ $name == python ]]; then
            sha256sum "$project/userland/install-python-config.pl" | cut -d' ' -f1
        fi
        if [[ $name == libatomic ]]; then
            (cd "$project/toolchain"; sha256sum cas-i386.h atomic-i386.c atomic-width.inc)
        fi
        if [[ $name == gcc ]]; then
            # The native g++ kit installs the SDK's published target headers
            # and static runtime archives along with the newly built frontend.
            (cd "$sdk/$target"; find "include/c++/${versions[gcc]}" -type f -print0 |
                sort -z | xargs -0r sha256sum
                sha256sum lib/libsupc++.a lib/libstdc++*.a lib/libstdc++.modules.json)
        fi
        # Header/library changes can affect configure probes and linking.
        # Adding an independent binary package keeps this cache usable.
        (cd "$stage"; find usr/include usr/lib lib -type f -print0 | sort -z | xargs -0r sha256sum)
    } | sha256sum | cut -d' ' -f1)
    payload="$work/packages/$name-$key"
    log="$work/logs/$name-$key.log"
    exec 9>"$work/locks/$name-$key"
    flock 9
    if [[ ! -d $payload ]]; then
        scratch=$(mktemp -d -- "$work/.build-$name.XXXXXXXX")
        mkdir "$scratch/source" "$scratch/payload"
        # 7-Zip's official source archive starts directly with C/ and CPP/.
        components=1
        [[ $name != 7zip ]] || components=0
        tar -xf "${archives[$name]}" --strip-components="$components" -C "$scratch/source"
        echo "Building $name ${versions[$name]} (log: $log)"
        # Keep configure and make errors fatal inside this subshell. Shell
        # errexit would be suppressed if build_package were an if condition.
        build_package "$name" "$scratch/source" "$scratch/payload" >"$log" 2>&1
        find "$scratch/payload" -name '*.la' -delete
        mv -T "$scratch/payload" "$payload"
        rm -rf -- "$scratch"; scratch=
    fi
    exec 9>&-
    cp -a "$payload/." "$stage/"
    if [[ $name == perl ]]; then
        install -d "$stage/usr/share/doc/perl"
        tar -xf "${archives[perl]}" -C "$stage/usr/share/doc/perl" --strip-components=1 \
            --no-same-owner "perl-${versions[perl]}/Artistic" "perl-${versions[perl]}/Copying"
    fi
    printf '%s\t%s\t%s\n' "$name" "${versions[$name]}" "${digests[$name]}" \
        >>"$stage/usr/share/386linux/packages.tsv"
    for patch_name in "${release_patches[@]}"; do
        printf '%s\t%s\t%s\n' "$patch_name" "${versions[$patch_name]}" "${digests[$patch_name]}" \
            >>"$stage/usr/share/386linux/packages.tsv"
    done
done

# Cross builds find libc through the compiler's sysroot. Copy SDK development
# files after those builds so host utilities cannot pick up 32-bit libc
# headers, and the cross linker resolves absolute paths inside libc.so scripts.
cp -a "$sysroot/usr/include/." "$stage/usr/include/"
for location in lib lib32 usr/lib usr/lib32; do
    [[ -d $sysroot/$location ]] || continue
    mkdir -p -- "$stage/$location"
    while IFS= read -r -d '' object; do
        case ${object##*/} in
            libatomic.*|lib386atomic.a)
                # The selected source-built runtime replaces the SDK copy.
                if [[ " ${packages[*]} " == *" libatomic "* ]]; then continue; fi
                ;;
        esac
        cp -a -- "$object" "$stage/$location/"
    done < <(find "$sysroot/$location" -maxdepth 1 \( -type f -o -type l \) \
        \( -name '*.a' -o -name '*.o' -o -name '*.so' -o -name '*.so.*' \) -print0)
done
# Keep one small UTF-8 locale, built from the same source as the installed libc.
if [[ ! -d $stage/usr/lib/locale/C.utf8 ]]; then
    locale_source=$(mktemp -d -- "$work/.locale.XXXXXXXX")
    tar -xf "${archives[glibc]}" --strip-components=1 -C "$locale_source" \
        "glibc-${versions[glibc]}/localedata"
    bash "$project/scripts/install-utf8-locale.sh" "$stage" "$locale_source/localedata"
    rm -rf -- "$locale_source"
fi
for command in bash cat cp dd echo env ln ls mkdir mv pwd rm rmdir sleep sync true false; do
    if [[ -x $stage/usr/bin/$command && ! -e $stage/bin/$command ]]; then
        ln -s "../usr/bin/$command" "$stage/bin/$command"
    fi
done
if [[ -x $stage/usr/bin/dash ]]; then
    ln -s ../usr/bin/dash "$stage/bin/sh"
else
    ln -s bash "$stage/bin/sh"
fi
[[ -e $stage/usr/bin/awk ]] || ln -s gawk "$stage/usr/bin/awk"
for entry in "$project"/userland/overlay/etc/*; do
    [[ ! -f $entry ]] || install -m 0644 "$entry" "$stage/etc/"
done
install -d "$stage/etc/init.d" "$stage/etc/modprobe.d" "$stage/usr/local/sbin" "$stage/var"
install -m 0755 "$project"/userland/overlay/etc/init.d/* "$stage/etc/init.d/"
install -m 0755 "$project"/userland/overlay/usr/local/sbin/* "$stage/usr/local/sbin/"
ln -s ../run "$stage/var/run"
chmod 0600 "$stage/etc/shadow"
ln -s /proc/mounts "$stage/etc/mtab"
perl "$project/userland/install-native-config.pl" "$stage" "$target" "$("$CC" -dumpfullversion)"
if [[ -x $stage/usr/bin/install-info ]]; then
    # Each package was installed in its own DESTDIR. Rebuild the merged
    # directory so Info can discover the manuals from every package.
    infodir="$stage/usr/share/info"
    for manual in "$infodir"/*.info "$infodir"/*.info.gz; do
        [[ -f $manual ]] || continue
        "$stage/lib/ld-linux.so.2" --library-path "$stage/lib:$stage/usr/lib" \
            "$stage/usr/bin/install-info" --quiet "$manual" "$infodir/.dir-new"
    done
    if [[ -f $infodir/.dir-new ]]; then mv "$infodir/.dir-new" "$infodir/dir"; fi
fi
if [[ -x $stage/usr/sbin/makewhatis ]]; then
    "$stage/lib/ld-linux.so.2" --library-path "$stage/lib:$stage/usr/lib" \
        "$stage/usr/sbin/makewhatis" "$stage/usr/share/man"
fi
# A small benchmark is useful on real 16 MiB machines, where compiling a
# test harness with native GCC would add unnecessary memory pressure.
"$CC" $CFLAGS "$project/tests/fixtures/startup.c" $TARGET_LDFLAGS \
    -o "$stage/usr/local/sbin/startup-bench"
while IFS= read -r -d '' executable; do
    if readelf -h "$executable" 2>/dev/null | grep -Eq 'Type:.*(EXEC|DYN)'; then
        "$strip" --strip-unneeded "$executable"
    fi
done < <(find "$stage" -type f \( -perm /111 -o -name '*.so' -o -name '*.so.*' \) -print0)
install -m 0644 "$lock" "$stage/usr/share/386linux/sources.lock"
install -m 0644 "$project/userland/sources.sha256" "$stage/usr/share/386linux/"
printf 'CFLAGS=%s\nCXXFLAGS=%s\nLDFLAGS=%s\n' "$CFLAGS" "$CXXFLAGS" "$TARGET_LDFLAGS" \
    > "$stage/usr/share/386linux/target-flags.txt"
printf '%s\n' "${packages[@]}" | sort >"$stage/usr/share/386linux/packages.list"
USERLAND_PACKAGES="$stage/usr/share/386linux/packages.list" perl "$project/tests/userland.t" "$stage"
chmod 0755 "$stage"
mv -Tn -- "$stage" "$root"
[[ ! -d $stage ]] || { echo "Output already exists: $root" >&2; exit 1; }
trap - EXIT
echo "386Linux userland ready at $root"
}

{ main "$@"; exit; }
