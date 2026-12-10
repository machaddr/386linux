#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

my $sdk = $ENV{TOOLCHAIN};
plan skip_all => 'Set TOOLCHAIN to test the GNU target runtimes' unless $sdk;
$sdk = abs_path($sdk);
my $tmp = tempdir(CLEANUP => 1);
my %source = (
    'atomics.c' => <<'C',
#include <stdint.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void)
{
    /* The GCC bootstrap must configure BID after glibc's fenv.h is installed. */
    volatile _Decimal64 decimal = 1.25dd;
    if ((int)(decimal + decimal) != 2)
        return 8;
    union {
        uint32_t word;
        uint8_t bytes[4];
        uint16_t halves[2];
    } state = { .word = 0x12345678 };
    uint8_t expected = 0x56;
    if (!__atomic_compare_exchange_n(&state.bytes[1], &expected, 0xab, 0,
                                     __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST))
        return 1;
    if (state.word != 0x1234ab78)
        return 2;
    if (__atomic_compare_exchange_n(&state.bytes[1], &expected, 0, 0,
                                    __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST) || expected != 0xab)
        return 3;
    if (__atomic_fetch_xor(&state.halves[1], 0xffff, __ATOMIC_SEQ_CST) != 0x1234
        || state.word != 0xedcbab78)
        return 4;

    unsigned int *shared = mmap(0, sizeof(*shared), PROT_READ | PROT_WRITE,
                                MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (shared == MAP_FAILED)
        return 5;
    pid_t child = fork();
    if (child < 0)
        return 6;
    for (unsigned int n = 0; n < 2000; n++)
        __sync_add_and_fetch(shared, 1);
    if (!child)
        _exit(0);
    int status;
    if (waitpid(child, &status, 0) != child || !WIFEXITED(status) || WEXITSTATUS(status))
        return 7;
    return *shared != 4000;
}
C
    'vector.cc' => <<'CPP',
#include <sstream>
#include <vector>
int main()
{
    std::vector<unsigned> digits = { 3, 8, 6 };
    std::ostringstream out;
    for (auto digit : digits)
        out << digit;
    return out.str() != "386";
}
CPP
);
for my $fixture (qw(atomic-runtime.c atomic-static.c)) {
    open my $input, '<', "$FindBin::Bin/fixtures/$fixture" or die $!;
    $source{$fixture} = do { local $/; <$input> };
    close $input or die $!;
}
for my $file (sort keys %source) {
    open my $out, '>', "$tmp/$file" or die $!;
    print {$out} $source{$file};
    close $out or die $!;
    my $driver = $file =~ /\.cc$/ ? 'g++' : 'gcc';
    my @extra = $file eq 'atomic-static.c' ? ('-static', '-latomic', '-pthread')
              : $file eq 'atomic-runtime.c' ? ('-pthread', '-ldl') : ();
    my $linked = system("$sdk/bin/i386-linux-gnu-$driver", '-Os', '-march=i386',
                        "$tmp/$file", @extra, '-o', "$tmp/probe") == 0;
    ok($linked, "$file links with the target $driver runtime");
    SKIP: {
        skip 'Set SDK_EXECUTE=1 on a Linux host with i386 ELF execution', 1 unless $ENV{SDK_EXECUTE};
        skip 'Compile failed', 1 unless $linked;
        my @loader = $file eq 'atomic-static.c' ? ()
                   : ("$sdk/sysroot/lib/ld-linux.so.2", '--library-path', "$sdk/sysroot/lib");
        is(system(@loader, "$tmp/probe"), 0, "$file executes with the target runtime");
    }
}
done_testing();
