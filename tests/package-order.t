use v5.20;
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempfile);
use Test::More;
my $project = "$FindBin::Bin/..";
sub names {
    open my $f, '<', $_[0] or die $!;
    return map { chomp; (split /\s+/)[0] } grep { !/^\s*(?:#|$)/ } <$f>;
}
my @selection = names("$project/userland/packages.list");
my @sources = names("$project/userland/sources.lock");
my @order = names("$project/userland/build-order.list");
is_deeply(\@selection, [sort @selection], 'package inventory is alphabetical');
is_deeply(\@sources, [sort @sources], 'source catalog is alphabetical');
is_deeply([sort @order], \@selection, 'build plan contains each selected package once');
my %position;
@position{@order} = 0 .. $#order;
for my $edge ([qw(ncurses readline)], [qw(zlib libarchive)], [qw(libpcap tcpdump)],
              [qw(libevent tmux)], [qw(pcre2 glib)], [qw(glib mc)],
              [qw(libarchive cmake)], [qw(zstd ccache)], [qw(libffi python)], [qw(python meson)],
              [qw(libressl openssh)], [qw(libidn2 whois)], [qw(vim netrw)]) {
    cmp_ok($position{$edge->[0]}, '<', $position{$edge->[1]}, "$edge->[0] precedes $edge->[1]");
}
open my $pipe, '-|', $^X, "$project/userland/resolve-order.pl", "$project/userland/packages.list" or die $!;
my @resolved = map { chomp; $_ } <$pipe>;
ok(close($pipe), 'full selection resolves');
is_deeply(\@resolved, \@order, 'alphabetical selection retains the dependency build order');
my ($subset, $path) = tempfile(UNLINK => 1);
print {$subset} "python\nglib\ncoreutils\n";
close $subset or die $!;
open $pipe, '-|', $^X, "$project/userland/resolve-order.pl", $path or die $!;
my @partial = map { chomp; $_ } <$pipe>;
ok(close($pipe), 'subset selection resolves');
is_deeply(\@partial, [qw(coreutils python glib)], 'subset input order does not change build prerequisites');
open my $lock, '<', "$project/userland/sources.lock" or die $!;
my %pins;
while (<$lock>) { next if /^#/; my ($name, @fields) = split; $pins{$name} = \@fields; }
is_deeply($pins{netrw}, $pins{vim}, 'Netrw uses the maintained source and security fixes of the selected Vim release');
is_deeply($pins{libatomic}, $pins{gcc}, 'the atomic runtime uses the matching GNU compiler source release');
done_testing;
