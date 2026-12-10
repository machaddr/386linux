use v5.20;
use strict;
use warnings;
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

my $dir = tempdir(CLEANUP => 1);
make_path("$dir/userland", "$dir/scripts");
copy("$FindBin::Bin/../scripts/check-gnu-releases.pl", "$dir/scripts/check-gnu-releases.pl") or die $!;
open my $fixture, '>', "$dir/userland/archive.pl" or die $!;
print {$fixture} <<'CATALOG';
print "bash\t5.3\tfixture\thttps://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz\n";
print "bash-patch-020\t5.3.20\tfixture\thttps://ftp.gnu.org/gnu/bash/bash-5.3-patches/bash53-020\n";
print "gcc\t16.2.0\tfixture\thttps://ftp.gnu.org/gnu/gcc/gcc-16.2.0/gcc-16.2.0.tar.xz\n";
CATALOG
close $fixture or die $!;
open my $curl, '>', "$dir/curl" or die $!;
print {$curl} <<'FAKE';
#!/usr/bin/env perl
use strict;
use warnings;
my $url = $ARGV[-1];
my @names = $url =~ m{/bash/$} ? qw(bash-5.2.tar.gz bash-5.3.tar.gz bash-5.4-rc1.tar.gz)
          : $url =~ m{/bash-5.3-patches/$} ? qw(bash53-009 bash53-025 bash53-025.sig)
          : $url =~ m{/gcc/$} ? qw(gcc-9.5.0/ gcc-16.2.0/ gcc-17.1.0/)
          : die "unexpected test URL $url";
print qq{<a href="$_">download</a>\n} for @names;
FAKE
close $curl or die $!;
chmod 0755, "$dir/curl" or die $!;
local $ENV{PATH} = "$dir:$ENV{PATH}";
open my $report, '-|', $^X, "$dir/scripts/check-gnu-releases.pl", qw(bash gcc) or die $!;
my $table = do { local $/; <$report> };
ok(close($report), 'queried both GNU release directory conventions');
like($table, qr/^bash\s+[\d.]+\s+5\.3\.25\s+\(review update\)/m, 'checks numbered patches and skips a release candidate');
like($table, qr/^gcc\s+[\d.]+\s+17\.1\.0\s+\(review update\)/m, 'compares numeric versions in GCC release subdirectories');
done_testing();
