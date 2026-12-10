use v5.20;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IO::Socket::INET;
use POSIX qw(WNOHANG);
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use BootConsole qw(probe_console);

my $family = $ENV{BOCHS_CPU_FAMILY} // 3;
die "BOCHS_CPU_FAMILY must be 3 or 4\n" unless $family =~ /\A[34]\z/;
my $binary_var = "BOCHS_${family}86";
my $bochs = $ENV{$binary_var};
plan skip_all => "Set $binary_var and BOCHS_BIOS_DIR for the pre-CPUID CPU test" unless $bochs;
my $bios = abs_path($ENV{BOCHS_BIOS_DIR} // '/usr/share/bochs');
my $image = abs_path($ENV{IMAGE} // 'dist/386linux-7.3.0.img');
my $memory = $ENV{BOCHS_RAM_MIB} // 16;
die "BOCHS_RAM_MIB must be a positive integer\n" unless $memory =~ /\A[1-9][0-9]*\z/;
my $logs = $ENV{BOOT_LOG_DIR} // 'build/boot-logs';
make_path($logs);
my $dir = tempdir('386linux-bochs-XXXXXXXX', TMPDIR => 1, CLEANUP => 1);
my $server = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0,
                                   Listen => 1, Proto => 'tcp') or die $!;
my $port = $server->sockport;
my $cyl = int((-s $image) / (16 * 63 * 512));
open my $cfg, '>', "$dir/bochsrc" or die $!;
print {$cfg} <<CFG;
display_library: nogui
megs: $memory
romimage: file="$bios/BIOS-bochs-legacy"
vgaromimage: file="$bios/VGABIOS-lgpl-latest.bin"
cpu: ips=20000000, reset_on_triple_fault=0
clock: sync=none
boot: disk
ata0-master: type=disk, mode=volatile, path="$image", journal="$dir/boot.redolog", cylinders=$cyl, heads=16, spt=63
com1: enabled=1, mode=socket-client, dev=127.0.0.1:$port
panic: action=fatal
CFG
close $cfg or die $!;
my $pid = fork // die $!;
if (!$pid) {
    close $server;
    open STDOUT, '>', "$logs/bochs-host.log" or die $!;
    open STDERR, '>&', STDOUT or die $!;
    exec $bochs, '-q', '-f', "$dir/bochsrc", '-log', "$logs/bochs-machine.log";
    die "Starting Bochs: $!";
}
my $text = eval {
    IO::Select->new($server)->can_read(10) or die "Bochs did not open COM1\n";
    my $uart = $server->accept or die $!;
    $uart->autoflush(1);
    open my $log, '>', "$logs/${family}86-no387.log" or die $!;
    $log->autoflush(1);
    probe_console($uart, $uart, $log, $ENV{BOOT_TIMEOUT} // 300);
};
my $err = $@;
kill 'TERM', $pid;
waitpid $pid, 0;
ok(defined $text, "${family}86 with $memory MiB and no x87 booted from the MBR and ran the GNU userland probe")
    or diag("$err Logs under $logs");
if (defined $text) {
    like($text, qr/^cpu family\s*:\s*$family\r*$/m, 'EFLAGS.AC identified the CPU family');
    like($text, qr/^model name\s*:\s*80${family}86-class processor\r*$/m, 'fallback model describes the detected family');
    for my $field ('model', 'vendor_id', 'stepping', 'cache size', 'cache_alignment') {
        like($text, qr/^\Q$field\E[ \t]*:[ \t]*unknown\r*$/m, "$field stays unknown without identification data");
    }
    like($text, qr/^cpuid level\s*:\s*-1\r*$/m, 'CPUID is unavailable');
    like($text, qr/^clflush size\s*:\s*0\r*$/m, 'CLFLUSH is unavailable');
    like($text, qr/^address sizes\s*:\s*unknown physical, 32 bits virtual\r*$/m, 'address widths distinguish the bus from the 32-bit address space');
    my $wp = $family == 3 ? 'no' : 'yes';
    like($text, qr/^wp\s*:\s*$wp\r*$/m, 'supervisor write protection reflects the boot probe');
    like($text, qr/^bugs[ \t]*:[ \t]*\r*$/m, 'Bochs pre-CPUID core has no reportable bug flags');
    like($text, qr/^fpu\s*:\s*no\r*$/m, 'guest detected no physical FPU');
    like($text, qr/^X87=1\.50\r*$/m, 'GNU userland ran x87 arithmetic using emulation');
}
done_testing();
