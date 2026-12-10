#!/usr/bin/env perl
use v5.20;
use strict;
use warnings;
use Digest::SHA;
use File::Path qw(make_path);
use File::Temp qw(tempfile);
use Fcntl qw(:flock);
use FindBin;

my $usage = "Usage: perl $0 manifest [PACKAGE ...] | fetch|verify CACHE [PACKAGE ...] | record CACHE PACKAGE ...\n";
my $mode = shift @ARGV;
my $cache = defined $mode && $mode ne 'manifest' ? shift @ARGV : undef;
my @selection = @ARGV;
die $usage unless defined $mode && ($mode eq 'manifest' ||
    (defined $cache && ($mode eq 'fetch' || $mode eq 'verify' || ($mode eq 'record' && @selection))));
my %wanted = map { $_ => 1 } @selection;
my $sums = "$FindBin::RealBin/sources.sha256";
open my $entries, '<', "$FindBin::RealBin/sources.lock" or die "Read sources.lock: $!";
flock($entries, LOCK_EX) or die "Lock source catalog: $!" if $mode eq 'record';
my %digests;
open my $hashes, '<', $sums or die "Read $sums: $!";
while (<$hashes>) {
    s/\r?\n\z//;
    next if /^#/ || !length;
    /^([0-9a-f]{64})  (\S+)$/ or die "Invalid checksum at line $.\n";
    $digests{$2} = $1;
}
close $hashes or die $!;
my (%names, %files, @packages);
while (<$entries>) {
    s/\r?\n\z//;
    next if /^#/ || !length;
    my ($name, $version, $url) = split /\s+/, $_, 3;
    $url =~ s/\{version\}/$version/g if defined $url;
    die "Invalid lock entry at line $.\n" unless defined $url &&
        $name =~ /\A[a-z0-9+.-]+\z/ && $version =~ /\A[0-9][a-zA-Z0-9.+-]*\z/ &&
        $url =~ m{\Ahttps://[^/\s]+/[^?\s]+/([a-zA-Z0-9_.+-]+)\z};
    my $file = $1;
    die "Duplicate entry at line $.\n" if $names{$name}++;
    # Bundled components may share one exact upstream archive. Different
    # URLs with the same basename must never overwrite each other's cache.
    die "Conflicting archive filename at line $.\n"
        if exists($files{$file}) && $files{$file} ne $url;
    $files{$file} = $url;
    next if @selection && !$wanted{$name};
    my $sum = $digests{$file};
    die "No recorded digest for $file. Use 'record CACHE $name' to adopt the new source.\n"
        if $mode ne 'record' && !defined $sum;
    if ($mode eq 'manifest') { print join("\t", $name, $version, $sum, $url), "\n"; }
    push @packages, [$url, $sum, $file];
}
die "Unknown package $_\n" for grep { !$names{$_} } @selection;
exit 0 if $mode eq 'manifest';
make_path($cache) unless $mode eq 'verify';

sub verify {
    my ($path, $expected) = @_;
    open my $input, '<:raw', $path or die "Open $path: $!";
    die "SHA-256 mismatch: $path\n" unless Digest::SHA->new(256)->addfile($input)->hexdigest eq $expected;
}
my %verified;
for my $package (@packages) {
    my ($url, $sum, $file) = @$package;
    next if $verified{$file}++;
    my $path = "$cache/$file";
    if ($mode ne 'record' && (-f $path || $mode eq 'verify')) {
        verify($path, $sum);
        next;
    }
    my ($fh, $partial) = tempfile('.source-XXXXXXXX', DIR => $cache, UNLINK => 1);
    close $fh or die $!;
    my @urls = ($url);
    if ($url =~ m{\Ahttps://ftp\.gnu\.org/gnu/(.+)}) {
        unshift @urls, "https://ftpmirror.gnu.org/$1", "https://mirrors.kernel.org/gnu/$1";
    }
    my $ok;
    for my $location (@urls) {
        $ok = system('curl', '--fail', '--silent', '--show-error', '--location', '--proto', '=https',
                     '--proto-redir', '=https', '--retry', '2', '--connect-timeout', '10',
                     '--speed-limit', '512', '--speed-time', '45', '--output', $partial, $location) == 0;
        last if $ok;
    }
    die "Download failed: $url\n" unless $ok;
    if ($mode eq 'record') {
        open my $in, '<:raw', $partial or die $!;
        $digests{$file} = Digest::SHA->new(256)->addfile($in)->hexdigest;
    } else {
        verify($partial, $sum);
    }
    rename $partial, $path or die "Publishing $path: $!";
}
if ($mode eq 'record') {
    my ($fh, $tmp) = tempfile('.checksums-XXXXXXXX', DIR => $FindBin::RealBin, UNLINK => 1);
    print {$fh} "$digests{$_}  $_\n" for sort grep { $files{$_} } keys %digests;
    close $fh or die $!;
    chmod 0644, $tmp or die $!;
    rename $tmp, $sums or die "Publishing $sums: $!";
}
printf "Verified %d source entries (%d archives) in %s\n", scalar @packages, scalar(keys %verified), $cache;
