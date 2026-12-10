#!/usr/bin/env perl
use v5.20;
use strict;
use warnings;
use FindBin;

# Compare the numeric release archives and numbered patch sets advertised by
# the GNU project directories. Keep builds pinned until a maintainer promotes
# a release and verifies its source.
my %filter = map { $_ => 1 } @ARGV;
my (%sources, %patches);
open my $catalog, '-|', $^X, "$FindBin::Bin/../userland/archive.pl", 'manifest' or die $!;
while (<$catalog>) {
    chomp;
    my ($name, $version, undef, $url) = split /\t/;
    next unless $url =~ m{^https://ftp\.gnu\.org/gnu/};
    if ($name =~ /^([\w-]+)-patch-(\d+)$/) {
        my ($pkg, $level) = ($1, int($2));
        $patches{$pkg} = [$url, $level] if !$patches{$pkg} || $level > $patches{$pkg}[1];
    } else {
        $sources{$name} = [$version, $url];
    }
}
close $catalog or die "Cannot read the source catalog\n";
die "No GNU archive entry for $_\n" for grep { !$sources{$_} } @ARGV;

sub links {
    my ($url) = @_;
    my $mirror = $url =~ s{^https://ftp\.gnu\.org/gnu/}{https://ftpmirror.gnu.org/}r;
    my $backup = $url =~ s{^https://ftp\.gnu\.org/gnu/}{https://mirrors.kernel.org/gnu/}r;
    for my $index ($mirror, $backup, $url) {
        open my $pipe, '-|', 'curl', '--fail', '--silent', '--show-error', '--location',
            '--proto', '=https', '--proto-redir', '=https', '--connect-timeout', '8',
            '--max-time', '25', $index or die "Start curl: $!";
        local $/;
        my $html = <$pipe> // '';
        return $html =~ /href=["']([^"'?#]+)["']/ig if close $pipe;
    }
    die "Read release directory $url\n";
}

sub numeric_version {
    my ($left, $right) = @_;
    my @left = split /\./, $left;
    my @right = split /\./, $right;
    while (@left || @right) {
        my $diff = (shift(@left) // 0) <=> (shift(@right) // 0);
        return $diff if $diff;
    }
    return 0;
}

printf "%-14s %-14s %s\n", 'Package', 'Pinned', 'GNU archive';
for my $name (sort keys %sources) {
    next if %filter && !$filter{$name};
    my ($pin, $url) = @{$sources{$name}};
    $url =~ s{[^/]+$}{};
    $url =~ s{gcc-\Q$pin\E/$}{} if $name eq 'gcc';
    my @versions = map {
        /^\Q$name\E-(\d+(?:\.\d+)*)(?:\.tar\.(?:xz|lz|gz|bz2)|\/)$/ ? $1 : ()
    } links($url);
    die "No release links matched $url for $name\n" unless @versions;
    my ($latest) = sort { numeric_version($b, $a) } @versions;
    if (my $patch = $patches{$name}) {
        my ($dir, $prefix) = $patch->[0] =~ m{^(.*/)([\w-]+-)\d+$}
            or die "Unexpected patch URL for $name\n";
        my @levels = map { /^\Q$prefix\E(\d+)$/ ? int($1) : () } links($dir);
        die "No numbered patches in $dir\n" unless @levels;
        my ($last) = sort { $b <=> $a } @levels;
        $latest .= ".$last" if numeric_version($latest, $pin) == 0;
        $pin .= ".$patch->[1]";
    }
    printf "%-14s %-14s %s%s\n", $name, $pin, $latest,
        numeric_version($latest, $pin) > 0 ? '  (review update)' : '';
}
