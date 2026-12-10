#!/usr/bin/env perl
# SPDX-License-Identifier: GPL-2.0-or-later
use v5.20;
use strict;
use warnings;
use FindBin;

my ($selection) = @ARGV;
die "Usage: perl $0 PACKAGE_LIST\n" unless defined($selection) && @ARGV == 1;

sub read_list {
    my ($path) = @_;
    open my $file, '<', $path or die "Read $path: $!";
    my (@names, %seen);
    while (<$file>) {
        s/\r?\n\z//;
        next if /^\s*(?:#|$)/;
        die "Invalid package in $path at line $.\n" unless /\A[a-z0-9-]+\z/;
        die "Duplicate package $_ in $path\n" if $seen{$_}++;
        push @names, $_;
    }
    close $file or die "Close $path: $!";
    return @names;
}

my @order = read_list("$FindBin::RealBin/build-order.list");
my %known = map { $_ => 1 } @order;
my @selected = read_list($selection);
die "Empty package selection\n" unless @selected;
die "No build order for package $_\n" for grep { !$known{$_} } @selected;
my %selected = map { $_ => 1 } @selected;
print "$_\n" for grep { $selected{$_} } @order;
