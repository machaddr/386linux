#!/usr/bin/env perl
use v5.20;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Find;

my ($objects, $source) = map { abs_path($_) } @ARGV;
die "Usage: perl $0 KBUILD_OBJECT_DIRECTORY KERNEL_SOURCE_DIRECTORY\n"
    unless @ARGV == 2 && -f "$objects/vmlinux" && -s "$objects/modules.order" && -f "$source/Makefile";
my %used;
find({no_chdir => 1, wanted => sub {
    return unless /\.cmd\z/ && -f $_;
    open my $input, '<', $_ or die "Read $_: $!";
    while (<$input>) {
        # Kbuild records primary sources as well as included C/assembler
        # fragments in its .cmd compiler dependency files.
        while (m{(?:^|[\s/])((?:drivers|sound)/[\w./+-]+\.(?:c|S|s|rs))(?=[\s\\;'"]|$)}g) {
            $used{$1} = 1 if -f "$source/$1";
        }
    }
}}, $objects);
die "Missing legacy IDE or module inputs. Build bzImage and modules first.\n"
    unless $used{'drivers/ata/pata_legacy.c'} && $used{'drivers/block/loop.c'};
print "# Driver source inputs used by the configured kernel and its modules.\n";
print "$_\n" for sort keys %used;
