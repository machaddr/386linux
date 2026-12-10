#!/usr/bin/env perl
use v5.20;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Find qw(find);
use File::Glob qw(bsd_glob);

my ($root, $stage, $sdk, $triple, $src, $host, $build) = @ARGV;
die "Usage: $0 ROOT STAGE SDK TRIPLE SOURCE HOST_BUILD TARGET_BUILD\n" unless @ARGV == 7;
my ($lib) = grep { -d } bsd_glob("$root/usr/lib/python3.*");
die "Missing installed Python library\n" unless $lib;
my @metadata = (bsd_glob("$lib/_sysconfigdata_*.py"), bsd_glob("$lib/_sysconfig_vars_*.json"),
                bsd_glob("$lib/config-*/Makefile"), bsd_glob("$lib/config-*/config.c"),
                bsd_glob("$root/usr/bin/python3.*-config"));

# Extension builds run on the target with its native GCC. CPython records the
# configure environment in both Makefile syntax and two sysconfig formats.
for my $file (@metadata) {
    open my $in, '<:raw', $file or die "$file: $!";
    my $data = do { local $/; <$in> };
    close $in or die "$file: $!";
    $data =~ s{\Q$sdk/bin/$triple-\E}{}g;
    $data =~ s{-Wl,-rpath-link,\Q$stage\E/(?:usr/)?lib}{}g;
    $data =~ s{\Q$stage\E(?=/)}{}g;
    $data =~ s{\Q$sdk/sysroot\E(?=/)}{}g;
    for my $path ($host, $build, $src) {
        # Configure resolves '..' in some variables and preserves it in others.
        for my $form ($path, abs_path($path)) {
            my $native = $path eq $host ? '/usr/bin' : '/usr/src/python';
            $data =~ s{\Q$form\E/python(?=[\s"',]|$)}{/usr/bin/python3}g if $path eq $host;
            $data =~ s{\Q$form\E}{$native}g;
        }
    }
    open my $out, '>:raw', $file or die "$file: $!";
    print {$out} $data or die "$file: $!";
    close $out or die "$file: $!";
}

# Keep normal bytecode ready for a slow CPU. Python can generate an optimized
# cache on demand. Regenerate sysconfig bytecode from the native settings.
find({ no_chdir => 1, wanted => sub {
    return unless /\.opt-[12]\.pyc\z/ || m{/__pycache__/_sysconfigdata_[^/]+\.pyc\z};
    unlink $File::Find::name or die "unlink $File::Find::name: $!";
}}, $lib);
