#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Temp qw(tempdir);
use Test::More;

my $sdk = $ENV{TOOLCHAIN};
plan skip_all => 'Set TOOLCHAIN to test the source-built GNU SDK' unless $sdk;
$sdk = abs_path($sdk);
my $cc = "$sdk/bin/i386-linux-gnu-gcc";
my $tmp = tempdir(CLEANUP => 1);
open my $source, '>', "$tmp/probe.c" or die $!;
print {$source} <<'C';
#include <gnu/libc-version.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
int main(void) { return puts(gnu_get_libc_version()) < 0; }
C
close $source or die $!;
is(system($cc, '-march=i386', '-O2', '-D_FORTIFY_SOURCE=3', '-c', "$tmp/probe.c", '-o', "$tmp/probe.o"),
   0, 'SDK compiles a fortified i386 program with GNU libc headers');
open my $link, '-|', $cc, '-Wl,-t', "$tmp/probe.o", '-o', "$tmp/probe" or die $!;
my (@foreign, %components);
while (<$link>) {
    chomp;
    next unless m{^/.+\.(?:o|a|so(?:\.[^/]+)?)$};
    next if $_ eq "$tmp/probe.o";
    my $canonical = abs_path($_) // $_;
    push @foreign, $canonical unless index($canonical, "$sdk/") == 0;
    $components{$1} = 1 if m{/([^/]+)$};
}
ok(close($link), 'SDK linker completed');
ok($components{'libc.so.6'} && $components{'ld-linux.so.2'}, 'link trace contains the GNU libc and dynamic loader');
is_deeply(\@foreign, [], 'all startup objects and target runtime libraries resolved inside the source-built SDK');
done_testing();
