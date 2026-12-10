#!/usr/bin/env perl
use v5.20;
use strict;
use warnings;
use File::Glob qw(bsd_glob);

# Upstream development tools record the compiler and flags used to build
# them. Native extensions must use the compiler and libraries on the image.
my ($root, $target, $gcc_version) = @ARGV;
die "Usage: $0 ROOT TARGET GCC_VERSION\n" unless @ARGV == 3 && -d $root;

# Supply the standard compiler invocation names for portable makefiles.
for my $standard (qw(c99 c17)) {
    next unless -x "$root/usr/bin/gcc";
    my $path = "$root/usr/bin/$standard";
    next if -e $path;
    open my $driver, '>', $path or die "Create $path: $!";
    print {$driver} "#!/bin/sh\nexec /usr/bin/gcc -std=$standard \"\$@\"\n" or die $!;
    close $driver or die $!;
    chmod 0755, $path or die $!;
}
my $gccdir = "/usr/lib/gcc/$target/$gcc_version";
my $tools = qr/gcc|g\+\+|ar|nm|objdump|readelf|ranlib|strip/;
my @files = ("$root/usr/bin/libtool", "$root/usr/include/gmp.h", "$root/usr/lib/bash/Makefile.inc",
             "$root/usr/lib/pkgconfig/bash.pc",
             "$root/usr/bin/curl-config", "$root/usr/lib/pkgconfig/libcurl.pc",
             "$root/usr/bin/ldns-config", "$root/usr/lib/pkgconfig/ldns.pc",
             "$root/usr/bin/ncursesw6-config",
             bsd_glob("$root/usr/lib/perl5/*/i386-linux/Config*.p{m,l}"));
for my $file (grep { -f } @files) {
    open my $in, '<', $file or die "Read $file: $!";
    my @lines = <$in>;
    close $in or die $!;
    my $original = join '', @lines;
    for (@lines) {
        # Keep Perl's historical configure command for its build report.
        next if /^config_args=/;
        s{(?:/[^\s"'=]*?/)?\Q$target\E-($tools)(?=[\s"',;]|$)}{$1}g;
        # These paths came from cross-build CPPFLAGS and LDFLAGS. The
        # native compiler searches its system include and libdirs itself.
        s{-(?:I|L)/[^\s'"]*/usr/(?:include|lib)(?=[\s'"]|$)}{}g;
        s{-Wl,-rpath-link,[^\s'"]+}{}g;
        if ($file =~ m{/bash/Makefile\.inc$}) {
            s/^BUILD_DIR = .*/BUILD_DIR = ./;
        }
        if ($file =~ m{/bin/libtool$}) {
            s/^LD="[^"]+\/ld"$/LD="ld"/;
            s/^sys_lib_search_path_spec="[^"]+"$/sys_lib_search_path_spec="$gccdir \/lib \/usr\/lib"/;
            s/^compiler_lib_search_dirs="[^"]+"$/compiler_lib_search_dirs="$gccdir \/lib \/usr\/lib"/;
            s/^compiler_lib_search_path="[^"]+"$/compiler_lib_search_path="-L$gccdir -L\/usr\/lib"/;
            s/^predep_objects="[^"]+"$/predep_objects="\/usr\/lib\/crti.o $gccdir\/crtbeginS.o"/;
            s/^postdep_objects="[^"]+"$/postdep_objects="$gccdir\/crtendS.o \/usr\/lib\/crtn.o"/;
        }
    }
    next if $original eq join '', @lines;
    open my $out, '>', $file or die "Write $file: $!";
    print {$out} @lines or die $!;
    close $out or die $!;
}
