use strict;
use warnings;
use FindBin qw($Bin);
use File::Temp qw(tempdir);
use Test::More;

plan skip_all => 'requires a POSIX shell' if $^O eq 'MSWin32';
my $scratch = tempdir(CLEANUP => 1);
my $loader = "$Bin/../userland/overlay/usr/local/sbin/386linux-load-modules";
open my $modprobe, '>', "$scratch/modprobe" or die $!;
print {$modprobe} <<'MOCK';
#!/bin/sh
printf '%s\n' "$*" >>"$LOAD_LOG"
test "$2" != missing_module
MOCK
close $modprobe or die $!;
chmod 0755, "$scratch/modprobe" or die $!;
local $ENV{LOAD_LOG} = "$scratch/calls";
local $ENV{PATH} = "$scratch:$ENV{PATH}";
is(system('sh', $loader, "$scratch/absent"), 0, 'a system without a module list can boot');
open my $list, '>', "$scratch/modules" or die $!;
print {$list} "# ISA cards\n\n  snd-sb16 port=0x220 irq=5 # jumper options\nmissing_module\nfloppy";
close $list or die $!;
is(system('sh', $loader, "$scratch/modules") >> 8, 1, 'a failed module request is reported');
open my $calls, '<', $ENV{LOAD_LOG} or die $!;
is_deeply([<$calls>], ["-- snd-sb16 port=0x220 irq=5\n", "-- missing_module\n", "-- floppy\n"],
          'parameters, comments, failures, and an unterminated final line are handled');
done_testing();
