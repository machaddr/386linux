#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use File::Basename qw(basename dirname);
use File::Find;
use File::Glob qw(bsd_glob);
use IPC::Open3;
use Symbol qw(gensym);
use Test::More;
use Digest::SHA;

my ($root) = @ARGV;
my $project = "$Bin/..";
my $selection = $ENV{USERLAND_PACKAGES} || "$project/userland/packages.list";
open my $list, '<', $selection or die "open $selection: $!";
my @selected = map { chomp; $_ } grep { /^[a-z0-9-]+$/ } <$list>;
my %selected = map { $_ => 1 } @selected;
is(scalar(keys %selected), scalar(@selected), 'package selection contains unique names');
open my $lock, '-|', $^X, "$project/userland/archive.pl", 'manifest' or die "read source manifest: $!";
my %pinned;
while (<$lock>) {
    next if /^\s*(?:#|$)/;
    chomp;
    my ($name, $version, $hash, $url) = split /\t/;
    BAIL_OUT("invalid source lock at line $.") unless $hash =~ /^[0-9a-f]{64}$/ && $url =~ m{^https://};
    $pinned{$name} = [$version, $hash];
}
close $lock or BAIL_OUT('could not read expanded source manifest');
is_deeply([grep { !$pinned{$_} } @selected], [], 'each selection has pinned upstream source');
unless ($root) {
    done_testing();
    exit;
}
open my $manifest, '<', "$root/usr/share/386linux/packages.tsv" or die $!;
my %installed;
while (<$manifest>) {
    chomp;
    my ($name, $version, $hash) = split /\t/;
    $installed{$name} = [$version, $hash];
}
my %expected = map { $_ => $pinned{$_} } ('glibc', @selected);
for my $pkg (@selected) {
    $expected{$_} = $pinned{$_} for grep { /^\Q$pkg\E-patch-/ } keys %pinned;
}
is_deeply(\%installed, \%expected, 'the installed manifest matches the sources and release patches');
my (@wrong_arch, @missing_library_paths, %needed, %provided);
find({no_chdir => 1, wanted => sub {
    $provided{basename($_)} = 1 if basename($_) =~ /\.so(?:\.|$)/;
    return if -l || !-f;
    open my $fh, '<:raw', $_ or die $!;
    read($fh, my $head, 20);
    return unless substr($head, 0, 4) eq "\x7fELF";
    push @wrong_arch, $_ unless substr($head, 4, 2) eq "\x01\x01" && unpack('v', substr($head, 18)) == 3;
    return unless unpack('v', substr($head, 16)) =~ /^[23]$/;
    my $file = $_;
    open my $deps, '-|', 'readelf', '-dW', $file or die $!;
    while (<$deps>) {
        $needed{$1} ||= $file if /\(NEEDED\).*\[(.+?)\]/;
        if (/\((?:RPATH|RUNPATH)\).*\[(.*?)\]/) {
            for my $directory (split /:/, $1) {
                push @missing_library_paths, "$file: $directory"
                    if $directory =~ m{^/} && !-d "$root$directory";
            }
        }
    }
    close $deps or die "could not inspect $file";
}}, $root);
is_deeply(\@wrong_arch, [], 'every installed ELF is 32-bit little-endian x86');
is_deeply([sort @missing_library_paths], [], 'absolute ELF library search paths exist in the guest');
my @missing = map { "$_ required by $needed{$_}" } sort grep { !$provided{$_} } keys %needed;
is_deeply(\@missing, [], 'all dynamic library dependencies are in the target filesystem');
ok(-x "$root/sbin/init" && -x "$root/sbin/telinit", 'SysVinit and telinit installed') if $selected{sysvinit};
if ($selected{gcc}) {
    my $release = "i386-linux-gnu/$pinned{gcc}->[0]";
    ok(-x "$root/usr/bin/cc" && -x "$root/usr/libexec/gcc/$release/cc1",
       'native C compiler driver and frontend installed');
    ok(-r "$root/usr/lib/gcc/$release/libgcc.a" && -r "$root/usr/lib/lib386atomic.a",
       'native C compiler runtime and original-386 atomic helpers installed');
    ok(-x "$root/usr/bin/g++" && -x "$root/usr/bin/c++" && -x "$root/usr/libexec/gcc/$release/cc1plus",
       'native GNU C++ drivers and frontend installed');
    my $headers = "$root/usr/include/c++/$pinned{gcc}->[0]";
    ok(-r "$headers/iostream" && -r "$headers/i386-linux-gnu/bits/c++config.h" &&
       -r "$root/usr/lib/libsupc++.a" && -r "$root/usr/lib/libstdc++.so",
       'target C++ headers, C++ ABI archive and shared linker name installed');
}
my @loader = ("$root/lib/ld-linux.so.2", '--inhibit-cache', '--library-path', "$root/lib:$root/usr/lib");
if ($selected{gcc}) {
    ok(-x "$root/usr/bin/gcc" && -x "$root/usr/bin/ld" && -x "$root/usr/bin/as",
       'native GNU compiler, assembler and linker are installed');
    is(system(@loader, "$root/usr/bin/gcc", '-dumpversion'), 0, 'native GCC driver runs');
    my $err = gensym;
    my $pid = open3(undef, my $out, $err, @loader, "$root/usr/bin/gcc",
                    '-###', "$root/usr/lib/crt1.o", '-o', '/dev/null');
    my $trace = do { local $/; <$err> // '' };
    close $out;
    waitpid $pid, 0;
    like($trace, qr{\s-m\s+elf_i386\s+-dynamic-linker\s+/lib/ld-linux\.so\.2\s},
         'native linker specs select the i386 ELF emulation and the GNU loader');
}
open my $loader_version, '-|', $loader[0], '--version' or die $!;
my $line = <$loader_version> // '';
while (<$loader_version>) {}
close $loader_version or die 'GNU dynamic loader failed';
like($line, qr/\b\Q$pinned{glibc}->[0]\E\b/, 'GNU dynamic loader reports the pinned glibc release');
if ($selected{bash}) {
    is(system(@loader, "$root/bin/bash", '--noprofile', '--norc', '-c',
              'test "$((6 * 7))" = 42'), 0, 'target Bash runs with the target libc');
}
if ($selected{gawk}) {
    is(system(@loader, "$root/usr/bin/gawk", 'BEGIN { exit sqrt(ARGV[1]) != 1.5 }', '2.25'),
       0, 'GNU Awk performs floating-point arithmetic');
}
if ($selected{perl}) {
    is(system(@loader, "$root/usr/bin/perl", '-e', 'exit((6 * 7 == 42) ? 0 : 1)'),
       0, 'target Perl runs with the target libc');
    my ($config) = bsd_glob("$root/usr/lib/perl5/*/i386-linux/Config.pm");
    my $inc = $config // '';
    $inc =~ s{/Config\.pm$}{};
    is(system(@loader, "$root/usr/bin/perl", '-I' . dirname($inc), "-I$inc", '-MConfig',
              '-e', 'exit($Config{cc} eq "gcc" && $Config{ar} eq "ar" ? 0 : 1)'),
       0, 'Perl extensions use the native compiler and archiver');
}
if ($selected{python}) {
    local $ENV{PYTHONHOME} = "$root/usr";
    local $ENV{PYTHONPATH};
    my $libpath = join ':', "$root/lib", "$root/usr/lib", "$root/usr/lib/python-openssl/lib";
    my $probe = 'import ctypes, hashlib, sqlite3, ssl, sys, sysconfig, zlib, bz2, lzma, decimal, readline, curses, dbm.gnu; '
              . 'assert sys.version.split()[0] == "' . $pinned{python}->[0] . '"; '
              . 'assert sysconfig.get_config_var("CC") == "gcc"; '
              . 'assert hashlib.pbkdf2_hmac("sha256", b"386", b"Linux", 1); '
              . 'assert ssl.OPENSSL_VERSION.startswith("OpenSSL "); '
              . 'fixed=ssl.SSLContext(ssl.PROTOCOL_TLSv1_2); assert fixed.minimum_version == fixed.maximum_version == ssl.TLSVersion.TLSv1_2; '
              . 'assert sqlite3.connect(":memory:").execute("select 386").fetchone() == (386,)';
    is(system($loader[0], '--inhibit-cache', '--library-path', $libpath,
              "$root/usr/bin/python3", '-BSc', $probe), 0,
       'native CPython imports its FFI, database, compression and private OpenSSL modules');
}
if ($selected{libiconv}) {
    is(system(@loader, "$root/usr/bin/gnu-iconv", '--version'),
       0, 'standalone GNU libiconv starts');
    ok(-x "$root/usr/bin/iconv", 'GNU libc iconv remains available');
}
if ($selected{e2fsprogs}) {
    ok(-x "$root/sbin/mkfs.ext4" && -x "$root/sbin/fsck.ext4", 'ext4 creation and repair tools installed');
}
if ($selected{vim}) {
    is(system(@loader, "$root/usr/bin/vim", '-Nu', 'NONE', '-i', 'NONE', '-n', '-es',
              '-c', 'if !has("quickfix") || !has("syntax") || !has("terminal") || !has("job") || !has("channel") | cquit | endif',
              '-c', 'qa!'), 0, 'Vim supports terminals, jobs, channels, syntax and compiler quickfix');
    my ($help_index) = bsd_glob("$root/usr/share/vim/vim*/doc/tags");
    ok(defined $help_index && -s $help_index && -x "$root/usr/bin/vi" && -x "$root/usr/bin/xxd",
       'Vim help, vi entry point and hex editor installed');
    ok(-s "$root/etc/vimrc" && -s "$root/usr/share/vim/vimfiles/colors/phosphor386.vim"
       && -s "$root/usr/share/vim/vimfiles/syntax/cfamily386.vim",
       'Vim system defaults, VGA palette and C/C++ syntax installed');
}
if ($selected{netrw}) {
    ok(-s "$root/usr/share/vim/vimfiles/pack/386linux/start/netrw/plugin/netrwPlugin.vim",
       'the explicitly catalogued Netrw explorer is installed as a startup package');
}
if ($selected{irssi}) {
    open my $config, '<', "$root/etc/irssi.conf" or die "Read Irssi defaults: $!";
    my $text = do { local $/; <$config> };
    like($text, qr/tls_verify\s*=\s*"yes"/, 'IRC preset verifies its TLS certificate');
    unlike($text, qr/tls_verify\s*=\s*"no"|port\s*=\s*"6667"/,
           'IRC defaults contain no plaintext or unverified server presets');
    like($text, qr/autoconnect\s*=\s*"no"/, 'IRC does not connect automatically');
}
if ($selected{neofetch}) {
    ok(-x "$root/usr/bin/neofetch", 'Neofetch installed');
    is(system('bash', '-n', "$root/usr/bin/neofetch"), 0, 'the patched Neofetch Bash script parses');
}
if ($selected{'util-linux'}) {
    ok(-x "$root/sbin/mkswap" && -x "$root/sbin/swapon" && -x "$root/sbin/swapoff",
       'swap file formatting, activation and deactivation utilities installed');
}
if ($selected{'procps-ng'}) {
    for my $app (qw(ps free top)) {
        my ($path) = grep { -x $_ } map { "$root/$_/$app" } qw(bin usr/bin);
        ok($path && system(@loader, $path, '--version') == 0, "procps $app starts");
    }
}
if ($selected{texinfo}) {
    is(system(@loader, "$root/usr/bin/info", '--version'), 0, 'GNU Info starts');
    ok(-f "$root/usr/bin/texi2any", 'GNU Texinfo formatter installed');
    if ($selected{coreutils}) {
        open my $index, '<', "$root/usr/share/info/dir" or die $!;
        ok(scalar(grep { /\(coreutils\)/i } <$index>), 'Info menu contains the Coreutils manual');
    }
}
my %network_commands = (
    iproute2 => ['usr/sbin/ip', '-Version'],
    dhcpcd   => ['usr/sbin/dhcpcd', '--version'],
    ethtool  => ['usr/sbin/ethtool', '--version'],
    wget     => ['usr/bin/wget', '--version'],
    rsync    => ['usr/bin/rsync', '--version'],
    ldns     => ['usr/bin/drill', '-v'],
    dropbear => ['usr/bin/dbclient', '-V'],
    openssh  => ['usr/bin/ssh', '-V'],
);
for my $pkg (sort grep { $selected{$_} } keys %network_commands) {
    my ($path, $flag) = @{$network_commands{$pkg}};
    is(system(@loader, "$root/$path", $flag), 0, "$pkg starts with the target loader and libraries");
}
my %additional_commands = (
    strace => ['usr/bin/strace', '-V'],
    pciutils => ['usr/bin/lspci', '--version'],
    dmidecode => ['usr/sbin/dmidecode', '--version'],
    hdparm => ['usr/sbin/hdparm', '-V'],
    smartmontools => ['usr/sbin/smartctl', '-V'],
    tcpdump => ['usr/sbin/tcpdump', '--version'],
    mtr => ['usr/sbin/mtr', '--version'],
    tmux => ['usr/bin/tmux', '-V'],
    lftp => ['usr/bin/lftp', '--version'],
    dos2unix => ['usr/bin/dos2unix', '--version'],
    fdupes => ['usr/bin/fdupes', '--version'],
    pv => ['usr/bin/pv', '--version'],
    dialog => ['usr/bin/dialog', '--version'],
    libarchive => ['usr/bin/bsdtar', '--version'],
    mc => ['usr/bin/mc', '--version'],
    cmake => ['usr/bin/cmake', '--version'],
    ccache => ['usr/bin/ccache', '--version'],
    meson => ['usr/bin/meson', '--version'],
    nmap => ['usr/bin/nmap', '--version'],
    iperf => ['usr/bin/iperf', '--version'],
    iperf3 => ['usr/bin/iperf3', '--version'],
    fping => ['usr/sbin/fping', '--version'],
    ipcalc => ['usr/bin/ipcalc', '--version'],
    whois => ['usr/bin/whois', '--version'],
    irssi => ['usr/bin/irssi', '--version'],
    lynx => ['usr/bin/lynx', '-version'],
    lzop => ['usr/bin/lzop', '--version'],
    lzip => ['usr/bin/lzip', '--version'],
    brotli => ['usr/bin/brotli', '--version'],
    '7zip' => ['usr/bin/7zz', 'i'],
    uncrustify => ['usr/bin/uncrustify', '--version'],
);
if ($selected{dash}) {
    is(readlink("$root/bin/sh"), '../usr/bin/dash', 'POSIX shell points to Dash');
    is(system(@loader, "$root/usr/bin/dash", '-c', q{test "$(printf '%s' 386)" = 386}), 0,
       'Dash runs with the target loader');
}
if ($selected{cmake}) {
    ok(-x "$root/usr/bin/ctest", 'CTest is installed with the native build tool');
    ok(!grep({ -x "$root/usr/bin/$_" } qw(cpack ccmake cmake-gui)),
       'the CMake package contains the command-line build and test tools');
}
if ($selected{cmocka}) {
    open my $symbols, '-|', 'readelf', '--dyn-syms', '--wide', "$root/usr/lib/libcmocka.so" or die $!;
    my $text = do { local $/; <$symbols> } // '';
    ok(close($symbols), 'CMocka shared library is readable');
    like($text, qr/\bGLOBAL\s+DEFAULT\s+\d+\s+_cmocka_run_group_tests\b/,
         'CMocka exports the native test runner');
}
if ($> == 0) {
    local $ENV{LC_ALL} = 'C.UTF-8';
    for my $pkg (sort grep { $selected{$_} } keys %additional_commands) {
        my ($path, $flag) = @{$additional_commands{$pkg}};
        my $base = basename($path);
        my ($installed_path) = grep { -x "$root/$_" }
            ($path, map { "$_/$base" } qw(usr/bin usr/sbin bin sbin));
        unless (defined $installed_path) { fail("$pkg command is installed"); next; }
        is(system('chroot', $root, "/$installed_path", $flag), 0,
           "$pkg starts with the installed target configuration and libraries");
    }
    is(system('chroot', $root, '/usr/bin/gdbus-codegen', '--help'), 0,
       'GLib code generation runs on the installed Python 3.11') if $selected{glib};
    if ($selected{'iana-etc'}) {
        is(system('chroot', $root, '/usr/bin/getent', 'protocols', 'icmp'), 0,
           'the installed protocol database resolves ICMP');
        is(system('chroot', $root, '/usr/bin/getent', 'services', 'ssh'), 0,
           'the installed service database resolves SSH');
    }
}
if ($selected{curl}) {
    # LibreSSL reads /etc/ssl/openssl.cnf during curl's global initialization.
    # Inspect the load paths on an unprivileged build host. The guest TLS test
    # performs real transfers against a local server with both curl and Wget.
    open my $deps, '-|', @loader, '--list', "$root/usr/bin/curl" or die $!;
    my $libs = do { local $/; <$deps> };
    ok(close($deps), 'curl resolves its shared library dependencies');
    for my $lib (qw(libcurl libssl libcrypto)) {
        like($libs, qr/^\s*\Q$lib\E\.so\.\S+ => \Q$root\E\/(?:usr\/)?lib\//m,
             "curl loads the staged $lib");
    }
    if ($> == 0) {
        is(system('chroot', $root, '/usr/bin/curl', '--version'), 0,
           'curl initializes with the target LibreSSL configuration');
    }
    open my $pem, '<:raw', "$root/etc/ssl/cert.pem" or die "Missing TLS trust bundle: $!";
    is(Digest::SHA->new(256)->addfile($pem)->hexdigest, $pinned{'curl-ca-bundle'}[1],
       'TLS clients use the selected Mozilla trust bundle');
}
if ($selected{libressl}) {
    ok(-x "$root/usr/bin/openssl" && -e "$root/usr/lib/libssl.so" && -s "$root/etc/ssl/openssl.cnf",
       'LibreSSL command, library and target configuration installed');
}
my %extra_tools = (cppi => 'cppi', ddrescue => 'ddrescue', gcal => 'gcal', gperf => 'gperf',
                   nettle => 'nettle-hash', recutils => 'recsel', pkgconf => 'pkg-config',
                   ninja => 'ninja', flex => 'flex', 'universal-ctags' => 'ctags',
                   global => 'global', gengetopt => 'gengetopt', patchutils => 'lsdiff',
                   cppcheck => 'cppcheck', git => 'git', gdb => 'gdb');
for my $pkg (sort keys %extra_tools) {
    next unless $selected{$pkg};
    my $command = $extra_tools{$pkg};
    my $option = $pkg eq 'nettle' ? '--help' : '--version';
    open my $probe, '-|', @loader, "$root/usr/bin/$command", $option or die $!;
    my @output = <$probe>;
    my $success = close $probe;
    ok($success && @output, "$command starts with the installed libraries");
}
done_testing();
