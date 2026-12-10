use v5.20;
use strict;
use warnings;
use File::Path qw(make_path);
use IPC::Open2;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use BootConsole qw(probe_console);

plan skip_all => 'Set BOOT_TEST=1 to run QEMU' unless $ENV{BOOT_TEST};
my $image = $ENV{IMAGE} // 'dist/386linux-7.3.0.img';
-f $image or BAIL_OUT("Missing $image");
my $logs = $ENV{BOOT_LOG_DIR} // 'build/boot-logs';
make_path($logs);
for my $case (['486dx', '486', 'yes'], ['486sx', '486,-fpu', 'no']) {
    my ($name, $cpu, $fpu) = @$case;
    # libslirp advertises its router and DNS server in ordinary user mode.
    # The guest checks the lease locally without connecting to the Internet.
    my $nic = $ENV{BOOT_DHCP} ? 'user,model=ne2k_pci,ipv6=off' : 'none';
    my $pid = open2(my $out, my $in, 'qemu-system-i386', '-machine', 'pc',
                    '-accel', 'tcg,tb-size=32,thread=single',
                    '-cpu', $cpu, '-m', $ENV{GUEST_RAM} // '32M', '-boot', 'c', '-display', 'none',
                    '-monitor', 'none', '-serial', 'stdio', '-nic', $nic, '-no-reboot',
                    '-snapshot', '-drive', "file=$image,format=raw,if=ide");
    open my $log, '>', "$logs/$name.log" or die $!;
    $log->autoflush(1);
    my $text = eval { probe_console($in, $out, $log, $ENV{BOOT_TIMEOUT} // 120) };
    my $error = $@;
    kill 'TERM', $pid;
    waitpid $pid, 0;
    close $log or die $!;
    ok(defined $text, "$name reached the 386Linux shell and accessed both filesystems")
        or diag("$error See $logs/$name.log");
    next unless defined $text;
    like($text, qr/^7\.3\.0-386linux\r*$/m, "$name booted the downstream 7.3.0 build");
    like($text, qr/^cpu family\s*:\s*4\r*$/m, "$name guest reports family four");
    like($text, qr/^vendor_id\s*:\s*GenuineIntel\r*$/m, "$name preserves the CPUID vendor string");
    like($text, qr/^model[ \t]*:[ \t]*8\r*$/m, "$name preserves CPUID model 8");
    like($text, qr/^stepping[ \t]*:[ \t]*0\r*$/m, "$name preserves a valid CPUID stepping of zero");
    like($text, qr/^wp\s*:\s*yes\r*$/m, "$name enforces supervisor write protection");
    like($text, qr/^bugs[ \t]*:[ \t]*\r*$/m, "$name has no reportable CPU bug flags");
    like($text, qr/^fpu\s*:\s*$fpu\r*$/m, "$name reports expected FPU presence");
    like($text, qr/^X87=1\.50\r*$/m, "$name completed user-space floating-point arithmetic");
}
done_testing();
