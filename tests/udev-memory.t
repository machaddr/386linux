use strict;
use warnings;
use FindBin qw($Bin);
use File::Temp qw(tempdir);
use Test::More;

plan skip_all => 'requires a POSIX shell' if $^O eq 'MSWin32';
my $work = tempdir(CLEANUP => 1);
my $start = "$Bin/../userland/overlay/usr/local/sbin/386linux-start-udev";
for my $case (['16384 kB', 1], ['5500 kB', 1], ['65536 kB', 0], ['unknown', 0]) {
    open my $meminfo, '>', "$work/meminfo" or die $!;
    print {$meminfo} "MemTotal: $case->[0]\n";
    close $meminfo or die $!;
    open my $args, '-|', 'sh', $start, '/bin/echo', "$work/meminfo" or die $!;
    my $line = <$args>;
    close $args or die 'udev wrapper failed';
    is($line, "--daemon --resolve-names=late" . ($case->[1] ? " --children-max=1" : "") . "\n",
       "udev worker limit for $case->[0]");
}
done_testing();
