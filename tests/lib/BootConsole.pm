package BootConsole;
use v5.20;
use strict;
use warnings;
use File::Basename qw(dirname);
use IO::Select;
use MIME::Base64 qw(encode_base64);
use Time::HiRes qw(time usleep);
use Exporter qw(import);
our @EXPORT_OK = qw(probe_console);

sub send_line {
    my ($tty, $line) = @_;
    $line .= "\r";
    # A 9600-baud link transmits at most 960 characters/s. Feeding a whole
    # shell command at once can overrun an emulated 16550 receive FIFO.
    while (length $line) {
        print {$tty} substr($line, 0, 8, '') or die "Write serial input: $!";
        usleep(10_000);
    }
}

# Keep each chunk within a 9600-baud serial tty's canonical line limit.
sub send_file_commands {
    my ($path, $destination) = @_;
    open my $source, '<:raw', $path or die "$path: $!";
    my $encoded = encode_base64(do { local $/; <$source> }, '');
    close $source or die "$path: $!";
    return map { "printf '%s' '$_' >>\"$destination\"" } $encoded =~ /(.{1,512})/g;
}

sub send_fixture_commands {
    my ($name, $destination) = @_;
    return send_file_commands(dirname(__FILE__) . "/../fixtures/$name", $destination);
}

# Construct each completion marker inside the guest so terminal echo cannot
# satisfy a test. Report the command that failed on the emulated hardware.
sub probe_console {
    my ($input, $output, $log, $seconds) = @_;
    my $deadline = time + $seconds;
    my $reader = IO::Select->new($output);
    my ($buffer, $state) = ('', 0);
    my @commands = (
        q{grep ' / ext4 ' /proc/mounts}, q{grep ' /boot vfat ' /proc/mounts},
        ($ENV{BOOT_NO_SWAP}
            ? q{grep -E '^SwapTotal:[[:space:]]+0 kB$' /proc/meminfo}
            : q{test "$(stat -c '%s:%a:%u:%g' /swapfile)" = 67108864:600:0:0 && grep -E '^/swapfile[[:space:]]+file[[:space:]]+65532[[:space:]]' /proc/swaps}),
        q{uname -r}, q{cat /proc/cpuinfo},
        q{(for d in bin sbin lib; do test "$(readlink /$d)" = usr/$d && test -d /usr/$d && test ! -L /usr/$d || exit 1; done) && test -s /usr/lib/modules/$(uname -r)/modules.dep},
        q{vim -Nu NONE -i NONE -n -es /tmp/editor-test -c 'call setline(1,"386Linux")' -c wq && grep -qx 386Linux /tmp/editor-test},
        q{neofetch --stdout > /tmp/neofetch && grep '^OS: 386Linux' /tmp/neofetch && grep '^CPU: .' /tmp/neofetch && grep '^Memory: .*MiB' /tmp/neofetch},
        q{test "$(cat /proc/1/comm)" = init}, q{udevadm control --ping},
        q{test "$(ls -d /usr/bin | wc -c)" -eq 9},
        q{grep -E '^(MemTotal|MemAvailable|SwapTotal):' /proc/meminfo},
        q{if test -x /usr/local/sbin/memory-report; then /usr/local/sbin/memory-report; fi},
        q{gawk 'BEGIN {printf "X87=%.2f\n",sqrt(ARGV[1]); exit}' 2.25},
        q{modprobe loop}, q{grep '^loop ' /proc/modules},
        q{for i in {1..60}; do test -b /dev/disk/by-label/386BOOT && break; sleep 1; done; udevadm info -q property -n /dev/disk/by-label/386BOOT | grep -x ID_FS_LABEL=386BOOT},
        q{if test -x /usr/bin/perl; then perl -e 'my $p = fork; defined $p or die; exit 23 unless $p; waitpid($p,0); exit(($? >> 8) != 23)'; fi},
        q{top -b -d 1 -n 2 >/tmp/386linux-top && test "$(grep -c '^Tasks:' /tmp/386linux-top)" = 2 && rm /tmp/386linux-top},
    );
    if ($ENV{BOOT_DHCP}) {
        push @commands,
            q{printf 'status\nquit\n' | ftp -inv | grep -F 'Connection addressing:' && ssh -V 2>&1 | grep -F OpenSSH && dbclient -V 2>&1 | grep -F Dropbear},
            q{modprobe ne2k-pci && udevadm settle --timeout=60},
            q{iface=$(ip -o link | awk -F': ' '$2 != "lo" {print $2; exit}'); test -n "$iface" && ethtool -i "$iface"},
            q{dhcpcd -4 -w -t 45 "$iface"},
            q{ip a | grep -F 'inet 10.0.2.15/24'},
            q{ip -4 -o address show dev "$iface" scope global | grep -F '10.0.2.15/24'},
            q{ip -4 route show default | grep -F "via 10.0.2.2 dev $iface"},
            q{grep -Eq '^nameserver[[:space:]]+10\.0\.2\.3([[:space:]]|$)' /etc/resolv.conf},
            q{(for pid in $(ps -u dhcpcd -o pid=); do grep -Eq '^Seccomp:[[:space:]]+2$' "/proc/$pid/status" && exit 0; done; exit 1)},
            q{ss -lnu},
            q{dhcpcd -4 -k "$iface"},
            q{(for i in {1..30}; do pgrep -u dhcpcd -x dhcpcd >/dev/null || exit 0; sleep 1; done; exit 1)},
            q{test -z "$(ip -4 -o address show dev "$iface" scope global)"};
    }
    if ($ENV{BOOT_ADMIN}) {
        push @commands,
            q{test -S /dev/log || syslogd -s -s -l -m 0 -r 256k:1},
            q{logger -t 386qa "test-$$" && (for n in 1 2 3 4 5; do grep -F "test-$$" /var/log/messages && exit 0; sleep 1; done; exit 1)},
            q{/bin/sh -c 'set -- "one two" three; test "$#" -eq 2 && printf "%s\n" "$@" | awk "END {exit (NR != 2)}"' && getconf _POSIX_VERSION},
            q{findmnt -n -o FSTYPE / | grep -x ext4 && lsblk -n -o TYPE | grep -w disk},
            q{pstree -p 1 | grep -F init && lsof -nP -a -p $$ -d cwd | grep -w cwd},
            q{mkfs.fat -C /tmp/qa.fat 1024 && fatlabel /tmp/qa.fat TESTVOL && fsck.fat -n /tmp/qa.fat && rm /tmp/qa.fat},
            q{parted -ms /dev/sda unit s print | grep -F ':fat16:'},
            q{sqlite3 :memory: "select json_object('n', 386);" | jq -e '.n == 386'},
            q{file -b /usr/bin/htop | grep -F 'ELF 32-bit LSB executable, Intel i386' && tree -L 1 /boot | grep -i vmlinuz},
            q{(set -o pipefail; for c in bzip2 lz4; do echo archive | "$c" -c | "$c" -dc | grep -qx archive || exit 1; done) && echo archive | xz -0c | xz -dc | grep -qx archive},
            q{echo archive | zstd --single-thread -1qc | zstd -qdc | grep -qx archive},
            q{man -w ls | grep '/man1/ls.1' && stow --version && parallel --version | head -1};
    }
    my $interactive_top = @commands;
    push @commands, 'top';
    if ($ENV{BOOT_NATIVE_GCC}) {
        push @commands,
            q{c99 -dM -E -x c /dev/null | grep -Fx '#define __STDC_VERSION__ 199901L' && c17 -dM -E -x c /dev/null | grep -Fx '#define __STDC_VERSION__ 201710L'},
            q{printf '%s\n' '#include <stdio.h>' '#include <stdatomic.h>' 'int main(void){atomic_int v=0; int expected=0; if(!atomic_compare_exchange_strong(&v,&expected,386)) return 1; return puts("Native GCC passed") < 0;}' | gcc -std=c11 -x c - -o /tmp/native-cc-probe && /tmp/native-cc-probe};
    }
    if ($ENV{BOOT_LEGACY_CPU}) {
        push @commands, q{legacy_source=$(mktemp /tmp/386linux-cpu.XXXXXXXX)};
        if ($ENV{BOOT_LEGACY_CPU_BINARY}) {
            push @commands,
                send_file_commands($ENV{BOOT_LEGACY_CPU_BINARY}, '$legacy_source.b64'),
                q{base64 -d "$legacy_source.b64" >"$legacy_source" && chmod +x "$legacy_source" && "$legacy_source" --require-cas};
        } else {
            push @commands,
                send_fixture_commands('legacy-cpu.c', '$legacy_source.b64'),
                q{base64 -d "$legacy_source.b64" >"$legacy_source.c" && gcc -Os -fno-pie -no-pie "$legacy_source.c" -pthread -lm -o "$legacy_source" && "$legacy_source" --require-cas};
        }
        push @commands, q{rm -f "$legacy_source" "$legacy_source.c" "$legacy_source.b64"};
    }
    if ($ENV{BOOT_VIM_DEVELOPMENT}) {
        push @commands, q{export VIM_PROBE_DIR=$(mktemp -d /tmp/386linux-vim.XXXXXXXX)},
                        send_fixture_commands('vim-development.vim', '$VIM_PROBE_DIR/probe.b64'),
                        q{cd "$VIM_PROBE_DIR" && base64 -d probe.b64 >probe.vim && vim -u /etc/vimrc -i NONE -n -es -S probe.vim || { cat errors; false; }},
                        q{cd / && rm -r "$VIM_PROBE_DIR"};
    }
    if ($ENV{BOOT_PYTHON}) {
        # Run separate processes to release extension memory between checks.
        push @commands,
            q{python3 -Ic 'import sys, sysconfig, math; assert sys.version_info[:2] == (3, 11); assert math.sqrt(2.25) == 1.5; assert sysconfig.get_config_var("CC") == "gcc"; print(sys.version)'},
            q{python3 -Ic 'import ctypes, os, sqlite3; assert ctypes.CDLL(None).getpid() == os.getpid(); assert sqlite3.connect(":memory:").execute("select 386").fetchone() == (386,)'},
            q{python3 -Ic 'import zlib, gzip; assert all(m.decompress(m.compress(b"386Linux")) == b"386Linux" for m in (zlib, gzip))'},
            q{python3 -Ic 'import bz2, lzma; d=b"386Linux"; assert bz2.decompress(bz2.compress(d, 1)) == d; f=[{"id":lzma.FILTER_LZMA2,"dict_size":4096,"preset":0}]; assert lzma.decompress(lzma.compress(d, filters=f)) == d'},
            q{python3 -Ic 'import ssl, hashlib; assert ssl.create_default_context().cert_store_stats()["x509_ca"] > 0; assert hashlib.pbkdf2_hmac("sha256", b"p", b"s", 1); print(ssl.OPENSSL_VERSION)'};
        if ($ENV{BOOT_NATIVE_GCC}) {
            push @commands,
                q{pydev=$(mktemp -d /tmp/386linux-pydev.XXXXXXXX) && cd "$pydev"},
                q{printf '%s\n' '#include <Python.h>' 'static struct PyModuleDef m={PyModuleDef_HEAD_INIT,"c386",NULL,-1,NULL};' 'PyMODINIT_FUNC PyInit_c386(void){PyObject *o=PyModule_Create(&m); if(o) PyModule_AddIntConstant(o,"cpu",386); return o;}' >c386.c},
                q{gcc -shared -fPIC $(python3-config --includes) c386.c -o c386$(python3-config --extension-suffix) && python3 -c 'import c386; assert c386.cpu == 386'},
                q{cd / && rm -r "$pydev"};
        }
    }
    if ($ENV{BOOT_DEVELOPMENT}) {
        push @commands, q{dev_probe=$(mktemp /tmp/386linux-dev.XXXXXXXX)},
                        send_fixture_commands('development.pl', '$dev_probe'),
                        q{base64 -d "$dev_probe" | perl && rm "$dev_probe"};
    }
    if ($ENV{BOOT_CLI_TOOLS}) {
        push @commands, q{cli_probe=$(mktemp /tmp/386linux-cli-probe.XXXXXXXX)},
                        send_fixture_commands('cli-tools.sh', '$cli_probe.b64'),
                        q{base64 -d "$cli_probe.b64" >"$cli_probe" && sh "$cli_probe" && rm "$cli_probe" "$cli_probe.b64"};
    }
    if ($ENV{BOOT_CCACHE}) {
        push @commands,
            q{ccache_probe=$(mktemp -d /tmp/386linux-ccache.XXXXXXXX) && cd "$ccache_probe" && export CCACHE_DIR="$ccache_probe/cache"},
            q{printf '%s\n' 'int main(void){return 0;}' >tiny.c; printf '%s\n' 'int main(){try{throw 386;}catch(int n){return n!=386;}}' >tiny.cc; ccache --zero-stats},
            q{ccache gcc -Os --param=ggc-min-expand=10 --param=ggc-min-heapsize=1024 -c tiny.c -o tiny.o},
            q{gcc tiny.o -Wl,--no-keep-memory -o tiny && ./tiny},
            q{ccache gcc -Os --param=ggc-min-expand=10 --param=ggc-min-heapsize=1024 -c tiny.c -o tiny.o},
            q{ccache g++ -Os -std=c++17 --param=ggc-min-expand=10 --param=ggc-min-heapsize=1024 -c tiny.cc -o tiny-cxx.o},
            q{g++ tiny-cxx.o -Wl,--no-keep-memory -o tiny-cxx && ./tiny-cxx},
            q{ccache g++ -Os -std=c++17 --param=ggc-min-expand=10 --param=ggc-min-heapsize=1024 -c tiny.cc -o tiny-cxx.o},
            q{ccache --print-stats | awk '$1 == "direct_cache_hit" || $1 == "preprocessed_cache_hit" {hits += $2} END {print "CCACHE-HITS=" hits; exit(hits < 2)}'},
            send_fixture_commands('atomic-runtime.c', '$ccache_probe/atomic-runtime.b64'),
            q{base64 -d atomic-runtime.b64 >atomic-runtime.c && gcc -Os atomic-runtime.c -pthread -ldl -o atomic-runtime && ./atomic-runtime},
            send_fixture_commands('atomic-static.c', '$ccache_probe/atomic-static.b64'),
            q{base64 -d atomic-static.b64 >atomic-static.c && gcc -Os -static atomic-static.c -latomic -pthread -o atomic-static && ./atomic-static},
            q{unset CCACHE_DIR; cd / && rm -r "$ccache_probe"};
    }
    if ($ENV{BOOT_MODERN_DEVELOPMENT}) {
        push @commands, q{modern_probe=$(mktemp /tmp/386linux-modern.XXXXXXXX)},
                        send_fixture_commands('development-modern.pl', '$modern_probe'),
                        q{base64 -d "$modern_probe" | perl && rm "$modern_probe"};
    }
    if ($ENV{BOOT_NETWORK_CLIENTS}) {
        push @commands, q{network_probe=$(mktemp /tmp/386linux-network-probe.XXXXXXXX)},
                        send_fixture_commands('network-clients.sh', '$network_probe.b64'),
                        q{base64 -d "$network_probe.b64" >"$network_probe" && sh "$network_probe" && rm "$network_probe" "$network_probe.b64"},
                        q{irc_probe=$(mktemp /tmp/386linux-irc-probe.XXXXXXXX)},
                        send_fixture_commands('irc-tls.py', '$irc_probe.b64'),
                        q{base64 -d "$irc_probe.b64" >"$irc_probe.py" && python3 "$irc_probe.py" && rm "$irc_probe.py" "$irc_probe.b64"};
    }
    if ($ENV{BOOT_NATIVE_CXX}) {
        push @commands,
            q{printf '%s\n' '#include <iostream>' '#include <stdexcept>' '#include <vector>' 'int main() { std::vector<int> a{3,8,6}; try { a.at(3); } catch (const std::out_of_range&) { std::cout << a[0] << a[1] << a[2] << std::endl; return 0; } return 1; }' >/tmp/native-cxx.cc},
            q{g++ -std=c++17 /tmp/native-cxx.cc -o /tmp/native-cxx && test "$(/tmp/native-cxx)" = 386},
            q{c++ -dumpmachine | grep -x i386-linux-gnu};
    }
    if ($ENV{BOOT_CMAKE}) {
        push @commands,
            q{test "$CMAKE_GENERATOR:$CMAKE_BUILD_TYPE:$CMAKE_BUILD_PARALLEL_LEVEL:$CTEST_PARALLEL_LEVEL" = Ninja:MinSizeRel:1:1},
            q{cmake --version && ctest --version && test ! -x /usr/bin/cpack && test ! -x /usr/bin/ccmake},
            q{cmake_probe=$(mktemp -d /tmp/386linux-cmake.XXXXXXXX) && cd "$cmake_probe"},
            q{printf '%s\n' 'cmake_minimum_required(VERSION 3.22)' 'project(probe C)' 'add_executable(probe probe.c)' 'enable_testing()' 'add_test(NAME probe COMMAND probe)' >CMakeLists.txt},
            q{printf '%s\n' 'int main(void) { return 0; }' >probe.c},
            q{cmake -S . -B build && grep -Fx CMAKE_GENERATOR:INTERNAL=Ninja build/CMakeCache.txt && grep -Fx CMAKE_BUILD_TYPE:STRING=MinSizeRel build/CMakeCache.txt},
            q{cmake --build build && ctest --test-dir build --output-on-failure},
            q{cd / && rm -rf -- "$cmake_probe"};
    }
    if ($ENV{BOOT_TLS}) {
        # The guest creates its own short-lived identity. Both clients must
        # reject it initially and verify it when the test CA is supplied.
        push @commands,
            q{ip link set lo up && tlsdir=$(mktemp -d) && cd "$tlsdir"},
            q{printf '%s\n' '[req]' 'distinguished_name=dn' 'x509_extensions=extensions' '[dn]' '[extensions]' 'subjectAltName=IP:127.0.0.1' 'basicConstraints=critical,CA:TRUE' 'authorityInfoAccess=OCSP;URI:http://localhost/ocsp,caIssuers;URI:http://localhost/issuer' 'crlDistributionPoints=URI:http://localhost/crl' >cert.conf},
            q{openssl ecparam -name prime256v1 -genkey -noout -out key.pem && openssl req -new -x509 -sha256 -days 2 -key key.pem -subj /CN=localhost -config cert.conf -out cert.pem},
            q{echo 386Linux-TLS >expected && printf 'HTTP/1.0 200 OK\r\nContent-Length: 13\r\nContent-Type: text/plain\r\n\r\n' >probe.txt && cat expected >>probe.txt},
            q{openssl s_server -accept 43443 -HTTP -cert cert.pem -key key.pem </dev/null >server.log 2>&1 & tls_pid=$!},
            q{url=https://127.0.0.1:43443/probe.txt; curl --retry 5 --retry-connrefused --retry-delay 1 --max-time 30 --cacert cert.pem -fsS "$url" >curl.txt && cmp expected curl.txt || { cat server.log; false; }},
            q{curl -sS --max-time 30 "$url" >/dev/null; test "$?" -eq 60},
            q{wget --tries=1 --timeout=30 -qO wget.txt "$url"; test "$?" -eq 5},
            q{wget --tries=1 --timeout=30 --ca-certificate=cert.pem -qO wget.txt "$url" && cmp expected wget.txt};
        push @commands,
            q{python3 -Ic 'import ssl, sys, urllib.request; c=ssl._ssl._test_decode_cert("cert.pem"); assert ("IP Address","127.0.0.1") in c["subjectAltName"]; assert c["OCSP"] == ("http://localhost/ocsp",); assert c["caIssuers"] == ("http://localhost/issuer",); assert c["crlDistributionPoints"] == ("http://localhost/crl",); ctx=ssl.create_default_context(cafile="cert.pem"); assert urllib.request.urlopen(sys.argv[1], context=ctx, timeout=30).read() == open("expected","rb").read()' "$url"}
            if $ENV{BOOT_PYTHON};
        push @commands, q{kill "$tls_pid" && cd / && rm -r -- "$tlsdir"};
    }
    if ($ENV{BOOT_STARTUP}) {
        my $binary = $ENV{BOOT_STARTUP_BINARY} // die "Set BOOT_STARTUP_BINARY to a target build of fixtures/startup.c\n";
        my $warm = $ENV{BOOT_STARTUP_WARM_SAMPLES} // 15;
        my $cold = $ENV{BOOT_STARTUP_COLD_SAMPLES} // 7;
        die "Startup sample counts must be between 1 and 101\n"
            if grep { !/\A(?:[1-9]|[1-9][0-9]|10[01])\z/ } ($warm, $cold);
        push @commands,
            q{startup=$(mktemp /tmp/386linux-startup.XXXXXXXX)},
            send_file_commands($binary, '$startup.b64'),
            q{base64 -d "$startup.b64" >"$startup" && chmod +x "$startup"},
            q{printf 'STARTUP-CLOCK='; cat /sys/devices/system/clocksource/clocksource0/current_clocksource; grep '^MemTotal:' /proc/meminfo},
            qq{"\$startup" warm $warm}, qq{"\$startup" cold $cold},
            q{rm -f "$startup" "$startup.b64"};
    }
    my ($step, $command_start, $quit_sent) = (0, 0, 0);
    local $SIG{PIPE} = 'IGNORE';
    while (time < $deadline) {
        next unless $reader->can_read(1);
        my $n = sysread($output, my $chunk, 8192);
        die "Guest console closed early\n" unless $n;
        print {$log} $chunk;
        $buffer .= $chunk;
        die "$1\n" if $buffer =~ /(Kernel panic[^\r\n]*)[\r\n]/;
        die "Coldplug timed out during startup\n" if $buffer =~ /Timed out while waiting for udev queue/;
        die "Guest could not mount the boot filesystem\n" if $buffer =~ /386Linux recovery console/;
        if ($state == 0 && $buffer =~ /boot:\s*/i) {
            send_line($input, $ENV{BOOT_NO_SWAP} ? 'serial 386linux.noswap' : 'serial');
            $state++;
        } elsif ($state == 1 && $buffer =~ /386Linux console ready.*?[#\$] /s) {
            $state = 2;
        } elsif ($state == 3) {
            # Wait for the task table on the actual terminal before pressing q.
            if ($step == $interactive_top && !$quit_sent &&
                substr($buffer, $command_start) =~ /COMMAND.*?\binit\b/s) {
                print {$input} 'q' or die "Quit interactive top: $!";
                $quit_sent = 1;
            }
            # Readline ends bracketed-paste mode with a carriage return.
            # A silent command's marker may start there instead of after LF.
            die "Guest command failed: $commands[$step]\n"
                if $buffer =~ /(?:\A|[\r\n])FAILED-$step[\r\n]/;
            next unless $buffer =~ /(?:\A|[\r\n])PASSED-$step[\r\n]/;
            if (++$step == @commands) {
                # Keep the serial log byte-for-byte. Return printable text to
                # the CPU, FPU and kernel-release assertions in the callers.
                $buffer =~ s/\e\[[0-?]*[ -\/]*[\@-~]//g;
                $buffer =~ s/\r\n?/\n/g;
                return $buffer;
            }
            $state = 2;
        }
        if ($state == 2) {
            $command_start = length $buffer;
            # Full-screen programs can leave a cursor-control sequence on the
            # last line. Start the result marker on a fresh line in both cases.
            send_line($input, "$commands[$step] && printf '\\n%s\\n' PASS'ED-$step' || printf '\\n%s\\n' FAIL'ED-$step'");
            $state = 3;
        }
    }
    die "Serial console timed out after $seconds seconds (stage $state, command $step)\n";
}
1;
