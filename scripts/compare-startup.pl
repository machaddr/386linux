#!/usr/bin/env perl
# SPDX-License-Identifier: GPL-2.0-or-later
use v5.20;
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Temp qw(tempfile);
use FindBin qw($Bin);
use Getopt::Long qw(GetOptions);

my ($before, $after, $output);
GetOptions('before=s' => \$before, 'after=s' => \$after, 'output=s' => \$output) or die usage();
die usage() unless defined($before) && defined($after) && defined($output) && !@ARGV;

open my $fixture, '<', "$Bin/../tests/fixtures/startup.c" or die $!;
my @apps = map { /^\s*\{\s*"([a-z0-9-]+)",\s*\{/ ? $1 : () } <$fixture>;
close $fixture or die $!;
die "No benchmark commands found\n" unless @apps;
my @rows;
for my $cpu (qw(486dx 486sx 386-no387)) {
    my ($old, $new) = ("$before/$cpu.log", "$after/$cpu.log");
    next unless -e $old || -e $new;
    my $baseline = read_samples($old);
    my $candidate = read_samples($new);
    for my $app (@apps) {
        for my $mode (qw(warm cold)) {
            my $key = "$app,$mode";
            my $a = $baseline->{$key} // die "Missing $key in $old\n";
            my $b = $candidate->{$key} // die "Missing $key in $new\n";
            die "Mismatched sample counts for $key on $cpu\n" unless $a->[0] == $b->[0];
            die "Clock too coarse for $key on $cpu\n" unless $a->[1] && $b->[1];
            push @rows, [$cpu, $app, $mode, $a->[0], $a->[1], $b->[1],
                        sprintf('%.2f', 100 * ($b->[1] - $a->[1]) / $a->[1]), $a->[2], $b->[2]];
        }
    }
}
die "No startup logs found\n" unless @rows;
my ($fh, $temp) = tempfile('.startup-XXXXXXXX', DIR => dirname($output), UNLINK => 1);
print {$fh} "cpu,application,cache,samples,baseline_median_us,candidate_median_us,change_percent,baseline_p90_us,candidate_p90_us\n";
print {$fh} join(',', @$_), "\n" for @rows;
close $fh or die "Write report: $!";
rename $temp, $output or die "Publish $output: $!";
print scalar(@rows), " comparisons written to $output (negative change is faster)\n";

sub read_samples {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Read $path: $!";
    my $text = do { local $/; <$fh> };
    close $fh or die $!;
    $text =~ s/\e\[[0-?]*[ -\/]*[\@-~]//g;
    $text =~ s/\r\n?/\n/g;
    my %samples;
    while ($text =~ /^STARTUP,([a-z0-9-]+),(warm|cold),(\d+),(\d+),(\d+),(\d+),(\d+)$/mg) {
        my ($app, $mode, @stats) = ($1, $2, $3, $4, $5, $6, $7);
        my ($n, $median, $p90, $min, $max) = @stats;
        die "Invalid timing statistics in $path\n"
            unless $n >= 1 && $n <= 101 && $min <= $median && $median <= $p90 && $p90 <= $max;
        die "Duplicate timing for $app,$mode in $path\n" if exists $samples{"$app,$mode"};
        $samples{"$app,$mode"} = \@stats;
    }
    return \%samples;
}

sub usage {
    return "Usage: $0 --before BASELINE_LOG_DIR --after CANDIDATE_LOG_DIR --output REPORT.csv\n";
}
