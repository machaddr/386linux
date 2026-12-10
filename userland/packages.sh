# SPDX-License-Identifier: GPL-2.0-or-later
# Upstream package recipes, sourced by scripts/build-userland.sh.

package_options() {
    local name=$1
    options=(--build="$build" --host="$target" --prefix=/usr --sysconfdir=/etc --disable-nls)
    custom_builder=
    build_inputs=()
    case "$name" in
        coreutils) options+=(--enable-single-binary=symlinks) ;;
        ncurses) options+=(--with-shared --without-debug --without-ada --without-cxx
                          --without-cxx-binding --without-tests --enable-overwrite) ;;
        readline) options+=(--with-curses --enable-shared) ;;
        bash) options+=(--without-bash-malloc --with-installed-readline --with-curses) ;;
        gawk) options+=(--without-mpfr) ;;
        grep) options+=(--disable-perl-regexp) ;;
        # These releases run locale probes even while cross-compiling. Use
        # gnulib's replacements for the two case-folding routines.
        diffutils|datamash) options+=(gl_cv_func_strcasecmp_works=no gl_cv_func_strncasecmp_works=no) ;;
        # cpio 2.15 declares a callback with an old-style argument list.
        cpio) options+=("CFLAGS=$CFLAGS -std=gnu17") ;;
        # The pure-Perl formatter works with the target Perl. XS configuration
        # otherwise discovers the build host's Perl library and headers.
        texinfo) options+=(--disable-perl-xs) ;;
        procps-ng) options+=(--without-systemd --without-elogind --disable-kill --disable-pidof
                             "NCURSES_CFLAGS=-I$stage/usr/include" NCURSES_LIBS=-lncursesw) ;;
        util-linux)
            custom_builder=build_util_linux
            # Keep the disk, tty, IPC and process tools. SysVinit owns the
            # session accounting commands and e2fsprogs supplies fsck.
            options+=(--disable-login --disable-su --disable-runuser --disable-sulogin
                      --disable-chfn-chsh --disable-uuidd --disable-kill --disable-fsck
                      --disable-last --disable-mesg --disable-wall --disable-zramctl
                      --disable-rfkill --disable-lsns --disable-nsenter --disable-unshare
                      --disable-chmem --disable-cramfs --disable-bfs --disable-minix
                      --disable-fstrim --disable-use-tty-group --disable-makeinstall-setuid
                      --disable-makeinstall-tty-setgid
                      --without-python --without-systemd --without-udev --without-econf
                      --without-readline --without-ncursesw --without-tinfo
                      --disable-makeinstall-chown --disable-nls --sbindir=/sbin)
            # The unprefixed ncurses6-config found in PATH belongs to the
            # build host. Use the target installation for interactive cfdisk.
            if [[ -x $stage/usr/bin/ncurses6-config && -e $stage/usr/lib/libncurses.so ]]; then
                options+=("NCURSES6_CONFIG=$stage/usr/bin/ncurses6-config")
            else
                options+=(--without-ncurses)
            fi
            ;;
        e2fsprogs)
            options+=(--disable-nls --disable-uuidd --disable-fuse2fs --disable-defrag
                      --disable-e2initrd-helper --sbindir=/sbin --with-root-prefix=)
            ;;
        sysvinit)
            custom_builder=build_sysvinit
            ;;
        kmod) custom_builder=build_kmod ;;
        eudev) options+=(--sbindir=/sbin --with-rootprefix=/
                        --with-rootlibdir=/usr/lib --with-rootlibexecdir=/lib/udev
                        --enable-kmod --enable-blkid --disable-manpages --disable-hwdb --disable-systemd-hwdb) ;;
        perl) custom_builder=build_perl; build_inputs+=(perl-cross) ;;
        ed) custom_builder=build_ed ;;
        # ddrescue's handwritten configure accepts compiler settings as
        # arguments and builds both recovery programs with the C++ driver.
        ddrescue) options=(--prefix=/usr "CXX=$CXX" "CXXFLAGS=$CFLAGS"
                          "CPPFLAGS=$CPPFLAGS" "LDFLAGS=$LDFLAGS") ;;
        gperf) options+=("CXXFLAGS=$CFLAGS") ;;
        gdb)
            custom_builder=build_native_gdb
            options+=(--target="$target" --disable-werror --disable-sim --disable-gprofng
                      --disable-gdbserver --disable-nls --without-python --without-guile
                      --without-debuginfod --without-babeltrace --without-intel-pt
                      --without-zstd --without-lzma --without-expat --without-source-highlight
                      --with-system-readline "--with-gmp=$stage/usr" "--with-mpfr=$stage/usr")
            ;;
        ninja) custom_builder=build_ninja ;;
        cppcheck) custom_builder=build_cppcheck ;;
        git) custom_builder=build_git; build_inputs+=(git-manpages) ;;
        tig) custom_builder=build_tig; options+=(--with-ncurses "--with-readline=$stage/usr" CURSES_LIBS=-lncursesw) ;;
        bats-core) custom_builder=build_bats ;;
        pkgconf) custom_builder=build_pkgconf ;;
        # glibc implements the allocating POSIX realpath extension.
        global) custom_builder=build_global; options+=(ac_cv_posix1_2008_realpath=yes "--with-ncurses=$stage/usr") ;;
        # The 4.1 holiday table uses traditional unprototyped callbacks.
        gcal) options+=("CFLAGS=$CFLAGS -std=gnu17") ;;
        # The image provides util-linux UUID support. Record encryption is an
        # optional libgcrypt extension outside the pinned package set.
        recutils) options+=(--disable-encryption) ;;
        # Keep the generic C algorithms on both CPUs. The public-key library
        # uses the target GMP staged earlier in the package list.
        nettle) options+=(--disable-assembler --disable-fat --disable-openssl) ;;
        inetutils) options+=(--disable-servers --disable-rlogind --disable-rcp
                            --with-path-procnet-dev=/proc/net/dev
                            --disable-rsh --disable-rlogin --disable-talk --disable-tftp) ;;
        iproute2) custom_builder=build_iproute2 ;;
        ethtool) options+=(--disable-netlink) ;; # Older NIC drivers implement SIOCETHTOOL.
        dhcpcd)
            custom_builder=build_dhcpcd
            options=(--os=linux --prefix=/usr --sbindir=/usr/sbin --sysconfdir=/etc
                     --localstatedir=/var --dbdir=/var/lib/dhcpcd --runstatedir=/run
                     --disable-ipv6 --enable-privsep --privsepuser=dhcpcd)
            ;;
        libressl) options+=(--disable-asm --disable-tests --disable-static --with-openssldir=/etc/ssl) ;;
        curl)
            custom_builder=build_curl
            build_inputs+=(curl-ca-bundle)
            options+=(--with-openssl --with-ca-bundle=/etc/ssl/cert.pem --without-ca-path
                      --disable-static --without-libpsl --without-libidn2 --without-zlib
                      --without-brotli --without-zstd --disable-ldap --disable-ldaps)
            ;;
        ldns) options+=(--with-drill --with-ssl="$stage/usr" --disable-gost
                        --disable-dane-ta-usage --disable-static) ;;
        # gnulib otherwise embeds its detected staging library directory.
        # The target libraries live in the guest's standard loader paths.
        wget) options+=(--with-ssl=openssl --without-libpsl --disable-iri --disable-pcre --disable-pcre2
                        --disable-rpath) ;;
        dropbear) custom_builder=build_ssh_clients; options+=(--disable-zlib) ;;
        rsync) options+=(--disable-xxhash --disable-zstd --disable-lz4 --disable-openssl
                        --disable-md5-asm --disable-roll-simd --disable-roll-asm
                        --with-included-zlib --disable-md2man --disable-idn) ;;
        # GMP 6.3.0's compiler probe passes arguments to an unprototyped
        # function. GCC 16 defaults to C23, which forbids that call.
        gmp) options+=(--disable-assembly --disable-cxx "CFLAGS=$CFLAGS -std=gnu17") ;;
        mpfr|mpc) options+=(--with-gmp="$stage/usr") ;;
        binutils) options+=(--target="$target" --disable-werror --disable-gprofng --disable-gdb
                           --disable-gold --disable-sim --disable-multilib --without-debuginfod
                           --without-zstd --disable-plugins) ;;
        gcc)
            custom_builder=build_native_gcc
            options+=(--target="$target" --enable-languages=c,c++ --with-arch=i386 --with-tune=i386
                      --disable-bootstrap --disable-multilib --disable-lto --disable-libcc1
                      --disable-cet --disable-werror --disable-default-pie --disable-default-ssp
                      --without-zstd --without-isl --with-gnu-as --with-gnu-ld
                      "--with-build-sysroot=$sdk/sysroot"
                      "--with-gmp=$stage/usr" "--with-mpfr=$stage/usr" "--with-mpc=$stage/usr")
            ;;
        mtools) options+=(--without-x) ;;
        rcs) options+=(ac_cv_path_ED=/usr/bin/ed) ;;
        screen) options+=(--disable-pam) ;;
        libiconv)
            custom_builder=build_libiconv
            options+=(--prefix=/usr/lib/libiconv --disable-shared --enable-static --enable-extra-encodings)
            ;;
        nano) options+=(--disable-libmagic) ;;
        dosfstools) options+=(--enable-compat-symlinks --sbindir=/sbin) ;;
        parted) options+=(--disable-device-mapper --without-readline --sbindir=/sbin) ;;
        lsof) options+=(--without-libtirpc --disable-selinux) ;;
        htop) options+=(--enable-unicode --disable-hwloc --disable-sensors --disable-capabilities) ;;
        xz) options+=(--disable-assembly --disable-ifunc --disable-static) ;;
        zlib) custom_builder=build_zlib ;;
        mandoc) custom_builder=build_mandoc ;;
        psmisc) custom_builder=build_psmisc ;;
        bzip2|lz4|zstd|tree) custom_builder=build_make_utility ;;
        jq) options+=(--with-oniguruma=builtin --disable-docs) ;;
        sqlite) options=(--build="$build" --host="$target" --prefix=/usr --fts5 --disable-readline) ;;
        file) custom_builder=build_file ;;
        sysklogd) options+=(--without-logger --sbindir=/usr/sbin --localstatedir=/var --runstatedir=/run) ;;
        stow) options+=(PERL=/usr/bin/perl) ;;
        vim)
            custom_builder=build_vim
            options+=(--with-features=normal --enable-gui=no --without-x --without-wayland
                      --with-tlib=ncursesw --enable-terminal --enable-multibyte
                      --disable-canberra --disable-libsodium --disable-selinux
                      --with-compiledby=386Linux vim_cv_uname_output=Linux vim_cv_uname_m_output=i386
                      vim_cv_terminfo=yes vim_cv_tgetent=zero)
            ;;
        neofetch) custom_builder=build_neofetch ;;
        libffi) options+=(--disable-multi-os-directory --disable-static) ;;
        python-openssl) custom_builder=build_python_openssl ;;
        python)
            custom_builder=build_python
            options=(--build="$build" --host="$target" --prefix=/usr --enable-shared
                     --without-static-libpython
                     --disable-test-modules --with-ensurepip=no --without-system-libmpdec
                     "--with-openssl=$stage/usr/lib/python-openssl" --with-openssl-rpath=/usr/lib/python-openssl/lib
                     "CPPFLAGS=-I$stage/usr/lib/python-openssl/include $CPPFLAGS"
                     "LDFLAGS=-L$stage/usr/lib/python-openssl/lib $LDFLAGS"
                     "LIBREADLINE_CFLAGS=-I$stage/usr/include" "LIBREADLINE_LIBS=-lreadline -lncursesw"
                     ac_cv_file__dev_ptmx=yes ac_cv_file__dev_ptc=no ac_cv_buggy_getaddrinfo=no
                     ac_cv_gcc_asm_for_x87=no "CFLAGS=$CFLAGS -std=gnu11")
            ;;
        gdbm) options+=(--disable-libgdbm-compat) ;;
        automake|autoconf) export PERL=/usr/bin/perl ;;
        strace) options+=(--enable-mpers=no --with-libunwind=no --with-libdw=no) ;;
        pciutils) custom_builder=build_pciutils ;;
        dmidecode|hdparm|dos2unix|moreutils|picocom) custom_builder=build_legacy_cli ;;
        smartmontools) custom_builder=build_memory_bounded;
                      options+=(--without-systemdsystemunitdir --without-libcap-ng --disable-smartd) ;;
        libpcap) options+=(--disable-dbus --without-libnl --disable-rdma --enable-shared) ;;
        tcpdump) options+=(--without-crypto --disable-smb) ;;
        socat) options+=(--disable-openssl) ;;
        mtr) custom_builder=build_mtr; options+=(--without-gtk --without-libcap) ;;
        libevent) options+=(--disable-openssl --disable-libevent-regress --disable-samples --disable-static) ;;
        tmux) options+=(--disable-utf8proc --disable-systemd
                        "LIBNCURSESW_CFLAGS=$CPPFLAGS" LIBNCURSESW_LIBS=-lncursesw) ;;
        lftp) custom_builder=build_lftp;
              options+=("--with-openssl=$stage/usr" --without-gnutls --without-libidn2 --disable-rpath
                        "--with-readline=$stage/usr" "--with-zlib=$stage/usr" --without-expat
                        LIBS=-lncursesw) ;;
        fdupes) options+=(--without-ncurses) ;;
        dialog) options+=(--with-ncursesw --without-x --disable-rpath
                          "NCURSES_CONFIG=$stage/usr/bin/ncursesw6-config") ;;
        libarchive) options+=(--disable-static --without-xml2 --without-expat --without-nettle
                              --without-openssl --without-mbedtls --without-lzo2) ;;
        pcre2) options+=(--disable-jit --disable-static) ;;
        glib|ipcalc) custom_builder=build_glib ;;
        mc) options+=(--with-screen=ncurses --with-search-engine=pcre2 --without-x --without-gpm-mouse
                      --with-subshell=optional --disable-vfs-sftp --disable-vfs-undelfs) ;;
        ccache) custom_builder=build_cmake_tool; build_inputs+=(ccache-xxhash) ;;
        cmake|brotli|cmocka|fmt|googletest|doctest|catch2|unity|libuv|uncrustify)
            custom_builder=build_cmake_tool ;;
        meson) custom_builder=build_native_meson ;;
        openssh) custom_builder=build_openssh;
            options+=(--with-privsep-user=sshd --with-privsep-path=/var/empty --without-pam
                      --without-selinux --without-libedit --without-security-key-builtin
                      --without-zstd --with-ssl-dir="$stage/usr") ;;
        nmap) custom_builder=build_memory_bounded;
              options+=(--without-zenmap --without-nmap-update --without-ndiff
                        --with-libpcap="$stage/usr" --with-libpcre="$stage/usr"
                        --with-openssl="$stage/usr" --without-liblua --without-libssh2) ;;
        iperf) options+=(--disable-web100) ;;
        iperf3) options+=(--without-openssl --disable-static) ;;
        fping) options+=(--disable-ipv6) ;;
        whois|ncompress|7zip|uthash) custom_builder=build_extra_cli ;;
        irssi) options+=(--with-perl=no --with-proxy=no --with-bot=no --with-otr=no
                         --with-ncurses="$stage/usr" --with-ssl --disable-static) ;;
        lynx) custom_builder=build_lynx;
              options+=(--with-screen=ncursesw --with-curses-dir="$stage/usr" --with-ssl="$stage/usr"
                        --with-zlib --enable-ipv6 --enable-widec --disable-rpath --disable-rpath-hack
                        "NCURSES_CONFIG=$stage/usr/bin/ncursesw6-config"
                        "CFLAGS=$CFLAGS -std=gnu17") ;;
        lzo) options+=(--disable-asm --enable-shared --disable-static "CFLAGS=$CFLAGS -std=gnu17") ;;
        lzop) options+=(--with-lzo --disable-static "CFLAGS=$CFLAGS -std=gnu17") ;;
        lzip) options=(--prefix=/usr "CXX=$CXX" "CXXFLAGS=$CXXFLAGS" "LDFLAGS=$LDFLAGS") ;;
        vim-*) custom_builder=build_vim_addon ;;
        netrw) custom_builder=build_netrw ;;
        iana-etc) custom_builder=build_network_databases ;;
        libatomic) custom_builder=build_libatomic ;;
        libidn2) options+=(--disable-rpath) ;;
    esac
}

build_network_databases() {
    install -Dm 0644 protocols "$2/etc/protocols"
    install -Dm 0644 services "$2/etc/services"
}

build_libatomic() (
    local payload=$2 source=$PWD
    # This runtime is built independently of the compiler frontends. Its
    # exported ABI is unchanged, so existing consumers need no relinking.
    install -m 0644 "$project/toolchain/cas-i386.h" libatomic/config/x86/386linux-cas.h
    unset CPPFLAGS
    export CFLAGS="$TARGET_CFLAGS -fno-link-libatomic"
    export LDFLAGS="$TARGET_LDFLAGS"
    # Upstream also stages its DSO beside the compiler during `make all`.
    # Give that intermediate copy a directory within this package's scratch.
    mkdir out "$source/../gcc"
    cd out
    "$source/libatomic/configure" --build="$build" --host="$target" \
        --prefix=/usr --libdir=/usr/lib --disable-multilib --disable-nls
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    # Keep one canonical SONAME file through the later merged-/usr step.
    cp -L "$payload/usr/lib/libatomic.so.1" "$payload/usr/lib/libatomic.runtime"
    rm -f "$payload/usr/lib/"libatomic.so*
    mv "$payload/usr/lib/libatomic.runtime" "$payload/usr/lib/libatomic.so.1"
    ln -s libatomic.so.1 "$payload/usr/lib/libatomic.so"
    install -Dm 0755 "$payload/usr/lib/libatomic.so.1" "$payload/lib/libatomic.so.1"
    # Weak modern ABI entries coexist with libatomic in static mixed builds;
    # legacy __sync entries continue to use the same kernel CAS service.
    "$CC" $CFLAGS -fPIC -fvisibility=hidden \
        -c "$project/toolchain/atomic-i386.c" -o atomic-i386.o
    "$AR" rcs "$payload/usr/lib/lib386atomic.a" atomic-i386.o
)

build_pciutils() {
    local payload=$2
    local args=("CROSS_COMPILE=$sdk/bin/$target-" "CC=$CC" "AR=$AR" "RANLIB=$RANLIB"
                HOST=i386-linux RELEASE=7.3.0 PREFIX=/usr MANDIR=/usr/share/man
                SHARED=yes ZLIB=yes DNS=no LIBKMOD=no HWDB=no STRIP=
                "OPT=$CFLAGS" "LDFLAGS=$LDFLAGS" "CPPFLAGS=$CPPFLAGS")
    make -j"${JOBS:-2}" "${args[@]}"
    make "${args[@]}" DESTDIR="$payload" install install-lib
}

build_memory_bounded() {
    local payload=$2
    ./configure "${options[@]}"
    make -j"${HEAVY_JOBS:-${JOBS:-2}}"
    make install DESTDIR="$payload"
}

build_lftp() {
    local payload=$2
    # Regenerate the patched Readline macro with the installed host tools,
    # rather than requiring the release tarball's exact Automake version.
    autoreconf -fi
    ./configure "${options[@]}"
    make -j"${HEAVY_JOBS:-${JOBS:-2}}"
    make install DESTDIR="$payload"
}

build_legacy_cli() {
    local name=$1 payload=$2
    local args=("CC=$CC" "AR=$AR" "CFLAGS=$CFLAGS $CPPFLAGS -std=gnu17" "LDFLAGS=$LDFLAGS")
    case "$name" in
        dmidecode)
            args+=(prefix=/usr MACHINE=i386)
            make -j"${JOBS:-2}" "${args[@]}"
            make "${args[@]}" DESTDIR="$payload" install
            ;;
        hdparm)
            # The upstream all target forces -j4. Build the binary directly.
            make -j"${JOBS:-2}" "${args[@]}" "STRIP=$strip" hdparm
            install -Dm 0755 hdparm "$payload/usr/sbin/hdparm"
            install -Dm 0644 hdparm.8 "$payload/usr/share/man/man8/hdparm.8"
            ;;
        dos2unix)
            args+=(ENABLE_NLS=0 prefix=/usr "STRIP=$strip")
            make -j"${JOBS:-2}" "${args[@]}"
            make "${args[@]}" DESTDIR="$payload" install
            ;;
        moreutils)
            # Keep GNU Parallel under its established name. This package's
            # unrelated parallel command would otherwise overwrite it.
            local bins='isutf8 ifdata ifne pee sponge mispipe lckdo errno'
            make -j"${JOBS:-2}" "${args[@]}" "BINS=$bins" $bins
            install -d "$payload/usr/bin" "$payload/usr/share/man/man1"
            local app
            for app in $bins vidir vipe ts combine zrun chronic; do
                install -m 0755 "$app" "$payload/usr/bin/$app"
            done
            # The source release includes pre-generated man pages.
            for app in $bins vidir vipe ts combine zrun chronic; do
                if [[ -f $app.1 ]]; then
                    install -m 0644 "$app.1" "$payload/usr/share/man/man1/"
                elif [[ -f $app.docbook ]]; then
                    xsltproc --nonet --stringparam man.authors.section.enabled 0 \
                        /usr/share/xml/docbook/stylesheet/docbook-xsl/manpages/docbook.xsl "$app.docbook"
                    install -m 0644 "$app.1" "$payload/usr/share/man/man1/"
                else
                    pod2man --center=' ' --release=moreutils "$app" >"$payload/usr/share/man/man1/$app.1"
                fi
            done
            ;;
        picocom)
            # Leave CPPFLAGS to upstream so VERSION_STR and serial options
            # are retained; headers are entirely local/system headers.
            make -j"${JOBS:-2}" "${args[@]}"
            install -Dm 0755 picocom "$payload/usr/bin/picocom"
            if [[ -f picocom.1 ]]; then
                install -Dm 0644 picocom.1 "$payload/usr/share/man/man1/picocom.1"
            else
                install -Dm 0644 picocom.1.md "$payload/usr/share/doc/picocom/manual.md"
            fi
            ;;
    esac
}

build_mtr() {
    local payload=$2
    [[ -x configure ]] || autoreconf -fi
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    # The release console runs as root; do not install a setuid helper.
    find "$payload" -type f -name mtr-packet -exec chmod 0755 {} +
}

build_glib() {
    local name=$1 payload=$2 compiler_c="'$CC'" compiler_cpp="'$CXX'"
    if command -v ccache >/dev/null 2>&1; then
        compiler_c="['$(command -v ccache)', '$CC']"
        compiler_cpp="['$(command -v ccache)', '$CXX']"
    fi
    cat >target.ini <<EOF
[binaries]
c = $compiler_c
cpp = $compiler_cpp
ar = '$AR'
strip = '$strip'
pkg-config = 'pkg-config'
[host_machine]
system = 'linux'
cpu_family = 'x86'
cpu = 'i386'
endian = 'little'
[properties]
needs_exe_wrapper = true
EOF
    local extra=()
    if [[ $name == ipcalc ]]; then
        extra=(-Duse_geoip=disabled -Duse_maxminddb=disabled -Duse_runtime_linking=disabled)
    else
        extra=(-Dtests=false -Dinstalled_tests=false -Ddocumentation=false -Dman-pages=disabled
               -Dnls=disabled -Dintrospection=disabled -Dselinux=disabled -Dxattr=false
               -Dlibmount=disabled -Dlibelf=disabled -Dsysprof=disabled -Dsystemtap=disabled
               -Ddtrace=disabled -Dglib_debug=disabled)
    fi
    meson setup out --cross-file target.ini --wrap-mode=nofallback --prefix=/usr --libdir=lib \
        --buildtype=minsize --default-library=shared "${extra[@]}"
    meson compile -C out -j "${JOBS:-2}"
    DESTDIR="$payload" meson install -C out --no-rebuild
}

build_cmake_tool() {
    local name=$1 payload=$2
    local settings=(-DBUILD_TESTING=OFF) launchers=() launcher
    local cpp_flags="$CXXFLAGS $CPPFLAGS --param=ggc-min-expand=10 --param=ggc-min-heapsize=16384"
    local link_flags=$LDFLAGS
    launcher=$(command -v ccache) || launcher=
    if [[ -n $launcher ]]; then
        launchers=("-DCMAKE_C_COMPILER_LAUNCHER=$launcher" "-DCMAKE_CXX_COMPILER_LAUNCHER=$launcher")
    fi
    case $name in
        cmake)
            # Resolve the shared C and C++ runtimes before searching staged libraries.
            link_flags="-L$sdk/$target/lib -L$sdk/sysroot/usr/lib $link_flags"
            settings+=(-DCMake_INSTALL_COMPONENTS=ON -DBUILD_CursesDialog=OFF -DBUILD_QtDialog=OFF
                       -DCMake_BUILD_LTO=OFF -DCMake_BUILD_PCH=OFF -DCMake_ENABLE_DEBUGGER=OFF
                       -DCMAKE_USE_SYSTEM_CURL=ON -DCMAKE_USE_SYSTEM_LIBARCHIVE=ON
                       -DCMAKE_USE_SYSTEM_ZLIB=ON -DCMAKE_USE_SYSTEM_BZIP2=ON
                       -DCMAKE_USE_SYSTEM_LIBLZMA=ON -DCMAKE_USE_SYSTEM_ZSTD=ON
                       -DCMAKE_USE_OPENSSL=OFF)
            ;;
        ccache)
            local xxhash="$PWD/ccache-xxhash"
            perl "$project/userland/archive.pl" fetch "$cache" ccache-xxhash
            mkdir "$xxhash"
            tar -xf "${archives[ccache-xxhash]}" -C "$xxhash" --strip-components=1 --no-same-owner
            CFLAGS="$CFLAGS -DBLAKE3_PORTABLE_ONLY"
            cpp_flags+=" -DBLAKE3_PORTABLE_ONLY"
            settings+=(-DENABLE_TESTING=OFF -DREDIS_STORAGE_BACKEND=OFF -DHTTP_STORAGE_BACKEND=OFF
                       -DDEPS=LOCAL -DDEP_XXHASH=DOWNLOAD "-DFETCHCONTENT_SOURCE_DIR_XXHASH=$xxhash"
                       -DHAVE_ASM_SSE2=OFF -DHAVE_C_SSE2=OFF -DHAVE_ASM_SSE41=OFF -DHAVE_C_SSE41=OFF
                       -DHAVE_ASM_AVX2=OFF -DHAVE_C_AVX2=OFF -DHAVE_ASM_AVX512=OFF -DHAVE_C_AVX512=OFF)
            ;;
        brotli) settings+=(-DBROTLI_DISABLE_TESTS=ON -DBUILD_SHARED_LIBS=ON) ;;
        cmocka) settings+=(-DUNIT_TESTING=OFF -DBUILD_SHARED_LIBS=ON) ;;
        fmt) settings+=(-DFMT_TEST=OFF -DFMT_DOC=OFF -DBUILD_SHARED_LIBS=ON) ;;
        googletest) settings+=(-Dgtest_build_tests=OFF -Dgmock_build_tests=OFF -DBUILD_SHARED_LIBS=ON) ;;
        doctest) settings+=(-DDOCTEST_WITH_TESTS=OFF -DDOCTEST_WITH_MAIN_IN_STATIC_LIB=OFF) ;;
        catch2) settings+=(-DCATCH_BUILD_TESTING=OFF -DCATCH_BUILD_EXAMPLES=OFF -DBUILD_SHARED_LIBS=ON) ;;
        unity) settings+=(-DUNITY_EXTENSION_FIXTURE=ON) ;;
        libuv) settings+=(-DLIBUV_BUILD_TESTS=OFF -DLIBUV_BUILD_BENCH=OFF -DLIBUV_BUILD_SHARED=ON) ;;
    esac
    cat >target.cmake <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR i386)
set(CMAKE_C_COMPILER "$CC")
set(CMAKE_CXX_COMPILER "$CXX")
set(CMAKE_AR "$AR")
set(CMAKE_RANLIB "$RANLIB")
set(CMAKE_STRIP "$strip")
set(CMAKE_FIND_ROOT_PATH "$stage" "$sdk/sysroot")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
EOF
    cmake -S . -B out -G Ninja -DCMAKE_TOOLCHAIN_FILE="$PWD/target.cmake" \
        -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_SYSCONFDIR=/etc \
        -DCMAKE_BUILD_TYPE=MinSizeRel "-DCMAKE_C_FLAGS=$CFLAGS $CPPFLAGS" \
        "-DCMAKE_CXX_FLAGS=$cpp_flags" \
        "-DCMAKE_C_FLAGS_MINSIZEREL=$CFLAGS -DNDEBUG" \
        "-DCMAKE_CXX_FLAGS_MINSIZEREL=$CXXFLAGS -DNDEBUG" \
        "-DCMAKE_EXE_LINKER_FLAGS=$link_flags" "-DCMAKE_SHARED_LINKER_FLAGS=$link_flags" \
        "-DCMAKE_MODULE_LINKER_FLAGS=$link_flags" "${launchers[@]}" "${settings[@]}"
    if [[ $name == cmake ]]; then
        cmake --build out --parallel "${HEAVY_JOBS:-${JOBS:-2}}" --target cmake ctest
        local component
        for component in Unspecified cmake ctest; do
            DESTDIR="$payload" cmake --install out --component "$component"
        done
    else
        cmake --build out --parallel "${HEAVY_JOBS:-${JOBS:-2}}"
        DESTDIR="$payload" cmake --install out
    fi
    if [[ $name == ccache ]]; then
        install -d "$payload/etc"
        printf '%s\n' 'max_size = 32M' >"$payload/etc/ccache.conf"
        install -Dm 0644 "$xxhash/LICENSE" "$payload/usr/share/doc/ccache/xxhash-LICENSE"
    fi
}

build_lynx() {
    local payload=$2
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    # Fail closed on certificate errors. Administrators can add a private CA
    # using SSL_CERT_FILE without disabling verification.
    printf '\nSSL_CERT_FILE:/etc/ssl/cert.pem\nFORCE_SSL_PROMPT:NO\n' >>"$payload/etc/lynx.cfg"
}

build_openssh() {
    local payload=$2
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install-nokeys DESTDIR="$payload"
    install -d -m 0755 "$payload/var/empty"
    # Host keys are generated by the administrator, never shared by images.
}

build_netrw() {
    local payload=$2
    local destination="$payload/usr/share/vim/vimfiles/pack/386linux/start/netrw"
    # Use Vim's maintained copy, including the security fixes in this release.
    install -d "$destination"
    cp -a runtime/pack/dist/opt/netrw/. "$destination/"
    VIM_HELP_DIR="$destination/doc" vim -Nu NONE -i NONE -n -es \
        -c 'execute "helptags" fnameescape($VIM_HELP_DIR)' -c 'qa!'
}

build_vim_addon() {
    local name=${1#vim-} payload=$2 directory
    local loading=start
    case $name in ale|tagbar|fugitive) loading=opt ;; esac
    local destination="$payload/usr/share/vim/vimfiles/pack/386linux/$loading/$name"
    install -d "$destination"
    for directory in plugin autoload ale_linters ftdetect ftplugin after indent syntax compiler doc colors; do
        [[ ! -d $directory ]] || cp -a "$directory" "$destination/"
    done
    # Generate help tags using the host editor; the files contain no host paths.
    if [[ -d $destination/doc ]]; then
        VIM_HELP_DIR="$destination/doc" vim -Nu NONE -i NONE -n -es \
            -c 'execute "helptags" fnameescape($VIM_HELP_DIR)' -c 'qa!'
    fi
}

build_extra_cli() {
    local name=$1 payload=$2
    case "$name" in
        whois)
            make -j"${JOBS:-2}" "CC=$CC" "CFLAGS=$CFLAGS $CPPFLAGS -std=gnu17" "LDFLAGS=$LDFLAGS" \
                HAVE_ICONV=1 HAVE_GETADDRINFO=1 HAVE_LIBIDN2=1
            make install prefix=/usr BASEDIR="$payload" DESTDIR="$payload"
            ;;
        ncompress)
            make -j"${JOBS:-2}" "CC=$CC" "CFLAGS=$CFLAGS -std=gnu17" "LDFLAGS=$LDFLAGS"
            install -Dm 0755 compress "$payload/usr/bin/compress"
            install -Dm 0644 compress.1 "$payload/usr/share/man/man1/compress.1"
            ;;
        7zip)
            # Retain upstream compile-only/large-file definitions, with Os last.
            make -C CPP/7zip/Bundles/Alone2 -f makefile.gcc -j"${HEAVY_JOBS:-${JOBS:-2}}" \
                "CC=$CC" "CXX=$CXX" USE_ASM= MY_ARCH= \
                "FLAGS_FLTO=$CFLAGS" "LDFLAGS=$LDFLAGS" CFLAGS_WARN_WALL=-Wall
            install -Dm 0755 CPP/7zip/Bundles/Alone2/_o/7zz "$payload/usr/bin/7zz"
            install -d "$payload/usr/share/doc/7zip"
            cp -a DOC/. "$payload/usr/share/doc/7zip/"
            ;;
        uthash)
            install -d "$payload/usr/include" "$payload/usr/share/doc/uthash"
            install -m 0644 src/*.h "$payload/usr/include/"
            cp -a doc/. "$payload/usr/share/doc/uthash/"
            ;;
    esac
}

build_native_meson() {
    local payload=$2 libdir=/usr/lib/python${versions[python]%.*}/site-packages
    install -d "$payload$libdir" "$payload/usr/bin" "$payload/usr/share/man/man1"
    cp -a mesonbuild "$payload$libdir/"
    install -m 0755 meson.py "$payload/usr/bin/meson"
    install -m 0644 man/meson.1 "$payload/usr/share/man/man1/meson.1"
    # Generate 3.11 bytecode with the target interpreter, not the host's
    # unrelated Python version. Each process uses the matching target loader.
    find "$payload$libdir/mesonbuild" -name '*.py' -print0 |
        xargs -0 -r -n32 -P"${JOBS:-2}" env -u PYTHONPATH -u PYTHONPYCACHEPREFIX \
            "PYTHONHOME=$stage/usr" "$stage/lib/ld-linux.so.2" --inhibit-cache \
            --library-path "$stage/lib:$stage/usr/lib" "$stage/usr/bin/python3" \
            -m compileall -q -s "$payload" -p /
}

build_util_linux() {
    local payload=$2
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    test -x "$payload/sbin/mkswap"
}

build_zlib() {
    local payload=$2
    CHOST="$target" ./configure --prefix=/usr
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
}

build_mandoc() {
    local payload=$2
    # mandoc reads a shell configuration file for toolchain and path settings.
    # Configure probes execute on the build host, which supports 32-bit x86.
    cat >configure.local <<EOF
CC="$CC"
CFLAGS="$CFLAGS $CPPFLAGS -std=gnu17"
LDFLAGS="$LDFLAGS"
PREFIX=/usr
MANDIR=/usr/share/man
MANPATH_BASE=/usr/share/man
MANPATH_DEFAULT=/usr/local/share/man:/usr/share/man
BINM_PAGER=/usr/bin/less
EOF
    ./configure
    make -j"${JOBS:-2}" AR="$AR"
    make install DESTDIR="$payload"
    install -Dm 0644 LICENSE "$payload/usr/share/doc/mandoc/LICENSE"
}

build_psmisc() {
    local payload=$2
    # psmisc checks the termcap entry points using the narrow library name.
    # The distribution's ncursesw exports those same entry points.
    sed -i 's/-lncurses\>/&w/g' configure
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
}

build_make_utility() {
    local name=$1 payload=$2
    local args=("CC=$CC" "AR=$AR" "CFLAGS=$CFLAGS" "LDFLAGS=$LDFLAGS")
    case $name in
        bzip2)
            make "${args[@]}" -j"${JOBS:-2}" libbz2.a bzip2 bzip2recover
            make "${args[@]}" PREFIX="$payload/usr" install
            # Upstream uses the staging prefix in its installed symlinks.
            for alias in bzegrep bzfgrep; do ln -sfn bzgrep "$payload/usr/bin/$alias"; done
            ln -sfn bzmore "$payload/usr/bin/bzless"
            ln -sfn bzdiff "$payload/usr/bin/bzcmp"
            mkdir -p "$payload/usr/share"
            mv "$payload/usr/man" "$payload/usr/share/man"
            ;;
        tree)
            make "${args[@]}" -j"${JOBS:-2}"
            make "${args[@]}" DESTDIR="$payload/usr/bin" MANDIR="$payload/usr/share/man" install
            ;;
        lz4|zstd)
            # Let the library targets append -fPIC and -shared to the
            # exported compiler flags.
            if [[ $name == zstd ]]; then
                # Even the C implementation probes CPUID for BMI2 dispatch.
                # The 80386 and early 80486 do not implement CPUID.
                export CPPFLAGS="$CPPFLAGS -DDYNAMIC_BMI2=0"
            fi
            make -j"${JOBS:-2}" CC="$CC" AR="$AR" ZSTD_NO_ASM=1 \
                PREFIX=/usr DESTDIR="$payload" install
            ;;
    esac
}

build_file() {
    local payload=$2 source=$PWD hostdir=$PWD/../file-for-build
    mkdir -p "$hostdir"
    (
        cd "$hostdir"
        unset CPPFLAGS CFLAGS CXXFLAGS LDFLAGS AR RANLIB PKG_CONFIG_LIBDIR PKG_CONFIG_SYSROOT_DIR
        CC="$CC_FOR_BUILD" "$source/configure" --disable-shared
        make -C src -j"${JOBS:-2}"
    )
    ./configure "${options[@]}" --disable-libseccomp
    make -j"${JOBS:-2}" FILE_COMPILE="$hostdir/src/file"
    make install DESTDIR="$payload" FILE_COMPILE="$hostdir/src/file"
}

build_vim() {
    local payload=$2 directory
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    # Install the editor, tutor, manuals, runtime and xxd for the text console.
    make -C src installvim installtools DESTDIR="$payload"
    # The separately catalogued netrw package owns the active explorer copy.
    find "$payload/usr/share/vim" -type d -path '*/pack/dist/opt/netrw' -prune \
        -exec rm -rf -- {} +
    ln -s vim "$payload/usr/bin/vi"
    install -Dm 0644 "$project/userland/vim/vimrc" "$payload/etc/vimrc"
    ln -s ../../../etc/vimrc "$payload/usr/share/vim/vimrc"
    for directory in colors syntax plugin; do
        install -d "$payload/usr/share/vim/vimfiles/$directory"
        install -m 0644 "$project/userland/vim/$directory/"*.vim "$payload/usr/share/vim/vimfiles/$directory/"
    done
}

build_neofetch() {
    make install PREFIX=/usr DESTDIR="$2"
}

build_python_openssl() (
    local payload=$2
    # OpenSSL builds against the SDK libc and its own headers and libraries.
    # The standard staging directories already contain LibreSSL.
    unset CPPFLAGS
    export LDFLAGS="$TARGET_LDFLAGS"
    ./Configure linux-generic32 shared no-asm no-apps no-docs no-tests \
        --prefix=/usr/lib/python-openssl --libdir=lib --openssldir=/etc/ssl
    make -j"${JOBS:-2}" build_libs
    make DESTDIR="$payload" install_dev install_runtime_libs
)

build_python() (
    local payload=$2 source=$PWD host=$PWD/../python-for-build target_dir=$PWD/../python-for-target
    local jobs=${JOBS:-2}
    mkdir -p "$host" "$target_dir"
    (
        cd "$host"
        unset CXX CXXFLAGS CPPFLAGS LDFLAGS AR RANLIB CC_FOR_BUILD BUILD_CC
        unset PKG_CONFIG_SYSROOT_DIR PKG_CONFIG_LIBDIR
        export CC=${HOST_CC:-cc} CFLAGS='-O1 -std=gnu11'
        "$source/configure" --without-ensurepip --disable-test-modules
        make -j"$jobs"
    )
    cd "$target_dir"
    "$source/configure" "${options[@]}" --with-build-python="$host/python"
    make -j"$jobs"
    make install DESTDIR="$payload" COMPILEALL_OPTS="-j$jobs --hardlink-dupes"
    # Tk is unavailable on the text console. Keep the console Python tools.
    rm -f "$payload/usr/bin/idle3" "$payload/usr/bin/idle${versions[python]%.*}"
    perl "$project/userland/install-python-config.pl" "$payload" "$stage" "$sdk" "$target" "$source" "$host" "$target_dir"
    # CPython treats optional extension compile failures as a successful build.
    # These modules are part of this distribution's required console profile.
    env -u PYTHONPATH -u PYTHONPYCACHEPREFIX "PYTHONHOME=$payload/usr" \
        "OPENSSL_CONF=$stage/etc/ssl/openssl.cnf" \
        "$stage/lib/ld-linux.so.2" --inhibit-cache \
        --library-path "$payload/usr/lib:$stage/lib:$stage/usr/lib:$stage/usr/lib/python-openssl/lib" \
        "$payload/usr/bin/python3" -BSc \
        'import _ssl, _hashlib, _ctypes, _sqlite3, _bz2, _lzma, _decimal, math, readline, zlib; import ssl; ssl.SSLContext(ssl.PROTOCOL_TLSv1_2)'
)

build_iproute2() {
    local payload=$2
    local args=("CC=$CC" "HOSTCC=$CC_FOR_BUILD" "CCOPTS=$CFLAGS" "AR=$AR"
                "KERNEL_INCLUDE=$sdk/sysroot/usr/include" SBINDIR=/usr/sbin
                "SUBDIRS=lib ip tc misc")
    ./configure --prefix=/usr --libdir=/usr/lib
    make -j"${JOBS:-2}" "${args[@]}"
    make "${args[@]}" install DESTDIR="$payload"
    local man_args=(-C man MANDIR=/usr/share/man CONF_ETC_DIR=/etc/iproute2
                    CONF_USR_DIR=/usr/share/iproute2 SBINDIR=/usr/sbin)
    make "${man_args[@]}"
    make "${man_args[@]}" install DESTDIR="$payload"
}

build_dhcpcd() {
    local payload=$2
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    # The unprivileged workers chroot into the service user's empty home.
    install -d -m 0755 "$payload/var/lib/dhcpcd/empty"
}

build_curl() {
    local payload=$2
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    perl "$project/userland/archive.pl" fetch "$cache" curl-ca-bundle
    install -Dm 0644 "${archives[curl-ca-bundle]}" "$payload/etc/ssl/cert.pem"
}

build_ssh_clients() {
    local payload=$2
    local programs='dbclient scp dropbearkey dropbearconvert'
    # This client-only build does not need a password verifier or x86 crypto assembly.
    printf '%s\n' '#define DROPBEAR_SVR_PASSWORD_AUTH 0' >localoptions.h
    export CPPFLAGS="$CPPFLAGS -DLTC_NO_ASM"
    ./configure "${options[@]}"
    make -j"${JOBS:-2}" PROGRAMS="$programs"
    make install PROGRAMS="$programs" DESTDIR="$payload"
    mv "$payload/usr/bin/scp" "$payload/usr/bin/dbscp"
    if [[ -f $payload/usr/share/man/man1/scp.1 ]]; then
        mv "$payload/usr/share/man/man1/scp.1" "$payload/usr/share/man/man1/dbscp.1"
    fi
}

build_libiconv() {
    local payload=$2
    # Keep the standalone GNU implementation and headers available alongside
    # glibc's iconv command and ABI. Its extended converters are linked in.
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    install -d "$payload/usr/bin"
    ln -s ../lib/libiconv/bin/iconv "$payload/usr/bin/gnu-iconv"
}

build_global() {
    local payload=$2
    ./configure "${options[@]}"
    # Upstream's --with-ncurses selects the narrow library name. This
    # distribution's headers and implementation use the wide-character ABI.
    make -j"${JOBS:-2}" CURSES_LIBS=-lncursesw
    make install CURSES_LIBS=-lncursesw DESTDIR="$payload"
    # The optional CGI server launches Python or Ruby. htags itself writes
    # static HTML and remains usable without an interpreter.
    rm -f "$payload/usr/bin/htags-server" "$payload/usr/share/man/man1/htags-server.1"
}

build_native_gdb() (
    local payload=$2 source_dir=$PWD
    # GDB has large C++ translation units. Collect compiler garbage sooner
    # so an all-core build also works on hosts with limited physical RAM.
    export CXXFLAGS="$CXXFLAGS --param=ggc-min-expand=10 --param=ggc-min-heapsize=4096"
    local compiler=$CXX
    if command -v ccache >/dev/null 2>&1; then compiler="$(command -v ccache) $CXX"; fi
    mkdir -p ../gdb-objects
    cd ../gdb-objects
    "$source_dir/configure" "${options[@]}"
    make -j"${HEAVY_JOBS:-${JOBS:-2}}" all-gdb "CXX=$compiler"
    make install-gdb DESTDIR="$payload" "CXX=$compiler"
)

build_ninja() {
    local payload=$2
    # Generate the build graph with host Python, then use the host Ninja to
    # produce the target executable. Neither step runs the i386 binary.
    python3 configure.py --platform=linux --without-browse
    ninja -j"${JOBS:-2}" ninja
    install -Dm 0755 ninja "$payload/usr/bin/ninja"
    install -Dm 0644 doc/manual.asciidoc "$payload/usr/share/doc/ninja/manual.asciidoc"
}

build_cppcheck() {
    local payload=$2 data=/usr/share/cppcheck
    make -j"${JOBS:-2}" CPPCHK_GLIBCXX_DEBUG= FILESDIR="$data" cppcheck
    install -Dm 0755 cppcheck "$payload/usr/bin/cppcheck"
    # The native analyzer uses these library models and platform descriptions.
    install -d "$payload$data/cfg" "$payload$data/platforms"
    install -m 0644 cfg/*.cfg "$payload$data/cfg/"
    install -m 0644 platforms/*.xml "$payload$data/platforms/"
}

build_bats() {
    ./install.sh "$2/usr" lib
}

build_tig() {
    local payload=$2
    ./configure "${options[@]}"
    make -j"${JOBS:-2}"
    make install install-doc-man DESTDIR="$payload"
}

build_git() {
    local payload=$2 helper
    local args=(prefix=/usr sysconfdir=/etc "CC=$CC" "AR=$AR" "CFLAGS=$CFLAGS $CPPFLAGS"
                "LDFLAGS=$LDFLAGS" "CURL_CFLAGS=$CPPFLAGS" CURL_LDFLAGS=-lcurl
                NO_OPENSSL=YesPlease NO_EXPAT=YesPlease NO_GETTEXT=YesPlease
                NO_TCLTK=YesPlease NO_PYTHON=YesPlease NO_PERL=YesPlease NO_RUST=YesPlease
                NO_INSTALL_HARDLINKS=YesPlease NO_STRLCPY=)
    # The bundled SHA implementations run on both CPU families. HTTPS uses
    # the staged libcurl and its installed CA bundle.
    make -j"${JOBS:-2}" "${args[@]}" all
    make "${args[@]}" install DESTDIR="$payload"
    perl "$project/userland/archive.pl" fetch "$cache" git-manpages
    install -d "$payload/usr/share/man"
    tar -xf "${archives[git-manpages]}" -C "$payload/usr/share/man" --no-same-owner ./man1 ./man5 ./man7
    # The NO_PERL/NO_PYTHON build installs placeholder commands for these
    # optional interfaces. The image exposes the implemented commands.
    for helper in archimport cvsexportcommit cvsimport cvsserver instaweb p4 send-email svn; do
        rm -f "$payload/usr/libexec/git-core/git-$helper" "$payload/usr/bin/git-$helper" \
              "$payload/usr/share/man/man1/git-$helper.1"
    done
}

build_pkgconf() {
    local payload=$2
    ./configure "${options[@]}" --with-pkg-config-dir=/usr/lib/pkgconfig:/usr/share/pkgconfig
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
    ln -sfn pkgconf "$payload/usr/bin/pkg-config"
}

build_native_gcc() (
    local name=$1 payload=$2 source_dir=$PWD gcc_lib runtime native_lib file
    local version=${versions[$name]}
    # GCC 16 passes its host CXXFLAGS to build-libcpp on the make command
    # line. Override C++ flags alongside C flags for build-machine programs.
    local args=('EXTRA_BUILD_FLAGS=CFLAGS="$(CFLAGS_FOR_BUILD)" CXXFLAGS="$(CXXFLAGS_FOR_BUILD)" LDFLAGS="$(LDFLAGS_FOR_BUILD)"')
    [[ -x $CXX && $("$CXX" -dumpfullversion) == "$version" &&
       $("$CC" -dumpfullversion) == "$version" ]] || {
        echo "Native GCC $version requires the matching 386Linux C and C++ SDK" >&2
        return 1
    }
    mkdir -p ../gcc-objects
    cd ../gcc-objects
    # Build-time generators execute on the build machine. The compiler we
    # install and the programs it produces both execute on the original 386.
    CXXFLAGS="$CFLAGS" CFLAGS_FOR_BUILD=-O1 CXXFLAGS_FOR_BUILD=-O1 \
        CC_FOR_TARGET="$CC" CXX_FOR_TARGET="$CXX" \
        CXX_FOR_BUILD="${HOST_CXX:-c++}" "$source_dir/configure" "${options[@]}"
    make -j"${JOBS:-2}" "${args[@]}" all-gcc
    make "${args[@]}" install-gcc DESTDIR="$payload"

    # The SDK has already built these exact target runtimes using the distro's
    # glibc and atomic ABI. Keep the native driver's search layout and preserve
    # all SONAME symlinks and GCC linker scripts.
    gcc_lib=$(dirname "$("$CC" -print-libgcc-file-name)")
    native_lib="$payload/usr/lib/gcc/$target/$version"
    install -d "$native_lib" "$payload/usr/lib"
    for file in crtbegin.o crtbeginS.o crtbeginT.o crtend.o crtendS.o libgcc.a libgcc_eh.a; do
        install -m 0644 "$gcc_lib/$file" "$native_lib/"
    done
    # A default specs file replaces GCC's registered target specs, including
    # the linker emulation and dynamic loader names. Keep the full native
    # driver's settings and add the original-386 atomic library.
    "$sdk/sysroot/lib/ld-linux.so.2" --library-path "$sdk/sysroot/lib:$sdk/$target/lib:$stage/usr/lib" \
        "$PWD/gcc/xgcc" -dumpspecs |
        sed '/^\*libgcc:$/ { n; /lib386atomic\.a/! s|$| %R/usr/lib/lib386atomic.a|; }' >"$native_lib/specs"
    grep -q 'lib386atomic.a' "$native_lib/specs"
    for file in "$gcc_lib"/crt*.o "$gcc_lib"/libgcov.a "$gcc_lib"/libgcc_s*; do
        [[ ! -f $file ]] || cp -a "$file" "$native_lib/"
    done
    runtime="$sdk/$target/lib"
    for file in "$runtime"/libgcc_s*.so* "$runtime"/libatomic*.so* "$runtime"/libatomic*.a; do
        [[ ! -f $file ]] || cp -a "$file" "$payload/usr/lib/"
    done
    # The bootstrap already installs the SDK's libgcc runtime in /lib. The
    # development linker name and the final image use that same object.
    ln -sfn ../../lib/libgcc_s.so.1 "$payload/usr/lib/libgcc_s.so.1"
    # Install the matching standard library headers for this compiler,
    # including target-specific bits/c++config.h. The runtime is already
    # present under its SONAME in /lib from the SDK bootstrap.
    install -d "$payload/usr/include/c++"
    cp -a "$sdk/$target/include/c++/$version" "$payload/usr/include/c++/"
    ln -s ../../lib/libstdc++.so.6 "$payload/usr/lib/libstdc++.so"
    install -m 0644 "$runtime/libsupc++.a" "$runtime"/libstdc++*.a "$payload/usr/lib/"
    install -m 0644 "$runtime/libstdc++.modules.json" "$payload/usr/lib/"
    test -x "$payload/usr/bin/g++" && test -x "$payload/usr/bin/c++"
    test -x "$payload/usr/libexec/gcc/$target/$version/cc1plus"
    ln -s gcc "$payload/usr/bin/cc"
)

build_sysvinit() {
    local name=$1 payload=$2
    local args=(-C src "CC=$CC" "CFLAGS=$CFLAGS" "LDFLAGS=$LDFLAGS" \
                "VERSION=${versions[$name]}" DISTRO=386Linux "ROOT=$payload")
    make "${args[@]}" -j"${JOBS:-2}"
    make "${args[@]}" install
    [[ -x "$payload/sbin/init" && -L "$payload/sbin/telinit" ]]
}

build_ed() {
    local payload=$2
    ./configure --prefix=/usr "CC=$CC" "CFLAGS=$CFLAGS" "LDFLAGS=$LDFLAGS"
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
}

build_kmod() {
    local payload=$2
    cat >target.ini <<EOF
[binaries]
c = '$CC'
ar = '$AR'
strip = '$strip'
pkg-config = 'pkg-config'
[host_machine]
system = 'linux'
cpu_family = 'x86'
cpu = 'i386'
endian = 'little'
[properties]
needs_exe_wrapper = true
EOF
    meson setup out --cross-file target.ini --prefix=/usr --libdir=lib --buildtype=minsize \
        -Dzlib=disabled -Dzstd=disabled -Dxz=disabled -Dopenssl=disabled \
        -Dmanpages=false -Ddocs=false -Dbuild-tests=false -Dmoduledir=/lib/modules
    meson compile -C out -j "${JOBS:-2}"
    DESTDIR="$payload" meson install -C out --no-rebuild
    install -d "$payload/sbin"
    for app in depmod insmod lsmod modinfo modprobe rmmod; do
        ln -sfn ../usr/bin/kmod "$payload/sbin/$app"
    done
}

build_perl() {
    local payload=$2
    perl "$project/userland/archive.pl" fetch "$cache" perl-cross
    tar -xf "${archives[perl-cross]}" --strip-components=1
    ./configure --target="$target" --prefix=/usr --cc="$CC" --host-cc="${HOST_CC:-cc}" \
        --target-tools-prefix="$sdk/bin/$target-" --disable-mod="DB_File GDBM_File NDBM_File ODBM_File" \
        -Doptimize="$CFLAGS" -Duseshrplib=false
    make -j"${JOBS:-2}"
    make install DESTDIR="$payload"
}
