use v5.20;
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Text::ParseWords qw(shellwords);

my $sdk = $ENV{TOOLCHAIN};
plan skip_all => 'Set TOOLCHAIN to check target optimization and ABI' unless $sdk;
my $cc = "$sdk/bin/i386-linux-gnu-gcc";
my $dir = tempdir(CLEANUP => 1);
open my $policy, '-|', 'bash', '-c', 'source "$1"; printf "%s\n" "$TARGET_CFLAGS" "$TARGET_LDFLAGS"',
    'target-policy', "$Bin/../scripts/target-flags.sh" or die $!;
my $compile_line = <$policy>;
my $link_line = <$policy>;
my @cflags = shellwords($compile_line);
my @ldflags = shellwords($link_line);
close $policy or die 'Cannot read target compiler policy';

open my $source, '>', "$dir/probe.c" or die $!;
print {$source} <<'C';
#include <fenv.h>
#include <stddef.h>
#include <linux/swab.h>
#include <asm/prctl.h>
#if !defined(__OPTIMIZE_SIZE__) || !defined(__i386__)
#error Target must optimize for size and use the i386 ABI
#endif
#if defined(__i486__) || defined(__i586__) || defined(__i686__) || defined(__SSE__) || defined(__MMX__)
#error Target requires instructions newer than i386
#endif
_Static_assert(sizeof(void *) == 4 && sizeof(long) == 4, "i386 data model");
_Static_assert(ARCH_386LINUX_CMPXCHG32 == 0x38600001, "ported kernel UAPI");
unsigned int swap_bytes(unsigned int value) { return __swab32(value); }
double probe(double value) { return value * 1.5; }
int main(void) {
    volatile unsigned int value = 0x12345678;
    return swap_bytes(value) != 0x78563412 || probe(1.0) != 1.5 || fegetround() != FE_TONEAREST;
}
C
close $source or die $!;
is(system($cc, @cflags, "$dir/probe.c", @ldflags, '-lm', '-o', "$dir/probe"), 0,
   'size policy compiles and links the baseline ISA with the normal x87 ABI');
is(system($cc, @cflags, '-fPIC', '-shared', "$dir/probe.c", @ldflags, '-lm', '-o', "$dir/probe.so"), 0,
   'the same policy builds a shared library');
if (-f "$dir/probe.so") {
    open my $elf, '-|', "$sdk/bin/i386-linux-gnu-readelf", '-SW', "$dir/probe.so" or die $!;
    my $sections = do { local $/; <$elf> };
    close $elf or die 'Cannot inspect shared object';
    like($sections, qr/\.gnu\.hash\s/, 'shared libraries use the GNU symbol hash');
    open my $asm, '-|', "$sdk/bin/i386-linux-gnu-objdump", '-d', "$dir/probe.so" or die $!;
    my $instructions = do { local $/; <$asm> };
    close $asm or die 'Cannot disassemble shared object';
    unlike($instructions, qr/\bbswap\b/, 'exported byte-swap headers do not emit a 486-only instruction');
}
if ($ENV{SDK_EXECUTE} && -f "$dir/probe") {
    is(system("$sdk/sysroot/lib/ld-linux.so.2", '--library-path', "$sdk/sysroot/lib", "$dir/probe"), 0,
       'optimized code calls libm and returns floating-point values correctly');
}
open my $cpp, '>', "$dir/probe.cc" or die $!;
print {$cpp} <<'CPP';
#include <sstream>
#include <stdexcept>
#include <vector>
#ifndef __OPTIMIZE_SIZE__
#error C++ must use the size policy too
#endif
int main() {
    std::vector<int> digits{3, 8, 6};
    try { (void)digits.at(10); }
    catch (const std::out_of_range& error) {
        std::ostringstream result;
        for (int digit : digits) result << digit;
        return result.str() != "386" || !error.what()[0];
    }
    return 1;
}
CPP
close $cpp or die $!;
is(system("$sdk/bin/i386-linux-gnu-g++", @cflags, "$dir/probe.cc", @ldflags, '-o', "$dir/probe-cxx"), 0,
   'C++ uses the size policy with vectors, streams and exceptions enabled');
if ($ENV{SDK_EXECUTE} && -f "$dir/probe-cxx") {
    is(system("$sdk/sysroot/lib/ld-linux.so.2", '--library-path', "$sdk/sysroot/lib", "$dir/probe-cxx"), 0,
       'optimized C++ preserves exception unwinding and its standard library ABI');
}
done_testing();
