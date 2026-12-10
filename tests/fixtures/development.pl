#!/usr/bin/perl
# SPDX-License-Identifier: GPL-2.0-or-later
use v5.20;
use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::More;

my $work = tempdir('386linux-dev-XXXXXXXX', TMPDIR => 1, CLEANUP => 1);
chdir $work or die "$work: $!";
$ENV{LC_ALL} = 'C';

sub write_file {
    my ($name, $text) = @_;
    open my $file, '>', $name or die "$name: $!";
    print {$file} $text or die "$name: $!";
    close $file or die "$name: $!";
}

sub output {
    my (@cmd) = @_;
    open my $pipe, '-|', @cmd or die "Starting @cmd: $!";
    my $text = do { local $/; <$pipe> } // '';
    close $pipe or die "@cmd exited with status $?\n$text";
    return $text;
}

write_file('compute.c', <<'C');
#include <stdio.h>
int twice(int n) { return n * 2; }
int main(void) { printf("%d\n", twice(21)); return 0; }
C
write_file('build.ninja', <<'NINJA');
rule compile
  command = cc -g -O0 $in -o $out
build compute: compile compute.c
NINJA
ok(system('ninja', '-j1') == 0, 'Ninja builds a native C program');
is(output('./compute'), "42\n", 'the native binary runs');
is(system('ctags', 'compute.c'), 0, 'Universal Ctags indexes the C source');
like(output('readtags', '-t', 'tags', 'twice'), qr/^twice\s+compute\.c/m, 'readtags resolves the function definition');
is(system('gtags'), 0, 'GNU Global builds its cross-reference database');
like(output('global', '-x', 'twice'), qr/twice\s+\d+\s+compute\.c/, 'GNU Global locates the definition');

write_file('scan.l', <<'LEX');
%option noyywrap
%%
[0-9]+  { puts(yytext); }
\n      ;
.       ;
%%
int main(void) { return yylex(); }
LEX
is(system('flex', 'scan.l'), 0, 'Flex generates a C scanner');
is(system('cc', '-o', 'scan', 'lex.yy.c'), 0, 'the scanner compiles against glibc');
write_file('input', "abc37\n");
is(output('sh', '-c', './scan < input'), "37\n", 'the scanner reads tokens');

write_file('args.ggo', <<'GGO');
package "checkargs"
version "1"
option "verbose" v "Verbose output" flag off
GGO
is(system('gengetopt', '-i', 'args.ggo'), 0, 'Gengetopt creates an option parser');
is(system('cc', '-c', 'cmdline.c'), 0, 'the generated option parser compiles');

write_file('suite.c', <<'C');
#include <check.h>
START_TEST(check_addition) { ck_assert_int_eq(1 + 2, 3); }
END_TEST
int main(void) {
    TCase *tc = tcase_create("sum");
    Suite *s = suite_create("arithmetic");
    tcase_add_test(tc, check_addition);
    suite_add_tcase(s, tc);
    SRunner *runner = srunner_create(s);
    srunner_run_all(runner, CK_NORMAL);
    int failed = srunner_ntests_failed(runner);
    srunner_free(runner);
    return failed != 0;
}
C
my @flags = split ' ', output('pkg-config', '--cflags', '--libs', 'check');
ok(grep($_ eq '-lcheck', @flags), 'pkg-config resolves the Check library');
is(system('cc', 'suite.c', '-o', 'suite', @flags), 0, 'a Check unit-test program links');
like(output('./suite'), qr/Checks: 1, Failures: 0, Errors: 0/, 'the installed test runner passes');
write_file('mock.c', <<'C');
#include <stdarg.h>
#include <stddef.h>
#include <setjmp.h>
#include <cmocka.h>
static void addition(void **state) { (void)state; assert_int_equal(1 + 2, 3); }
int main(void) {
    const struct CMUnitTest tests[] = { cmocka_unit_test(addition) };
    return cmocka_run_group_tests(tests, NULL, NULL);
}
C
my @mock_flags = split ' ', output('pkg-config', '--cflags', '--libs', 'cmocka');
is(system('cc', '-o', 'mock', 'mock.c', @mock_flags), 0, 'a CMocka test compiles');
is(system('./mock'), 0, 'CMocka executes the native test');
write_file('program.bats', <<'BATS');
@test "compiled program returns 42" {
    run ./compute
    [ "$status" -eq 0 ] && [ "$output" = 42 ]
}
BATS
like(output('bats', '--tap', 'program.bats'), qr/^ok 1 compiled program returns 42/m, 'Bats tests the compiled program');

is(system('cppcheck', '--quiet', '--error-exitcode=2', 'compute.c'), 0, 'Cppcheck analyzes a C translation unit');
write_file('change.diff', "--- before/compute.c\n+++ after/compute.c\n@@ -1 +1 @@\n-old\n+new\n");
like(output('lsdiff', 'change.diff'), qr/compute\.c/, 'patchutils lists the changed source file');
like(output('diffstat', 'change.diff'), qr/1 file changed/, 'diffstat reports the changed source file');

is(system('git', 'init', '-q', 'local'), 0, 'Git initializes a local repository');
write_file('local/answer.c', "int answer(void) { return 42; }\n");
is(system('git', '-C', 'local', 'add', 'answer.c'), 0, 'Git stages a native source file');
is(system('git', '-C', 'local', '-c', 'user.name=386Linux', '-c', 'user.email=test@localhost',
          'commit', '-qm', 'Add answer'), 0, 'Git records a commit');
is(system('git', 'clone', '-q', 'local', 'checkout'), 0, 'Git clones the local history');
write_file('checkout/answer.c', "int answer(void) { return 43; }\n");
like(output('git', '-C', 'checkout', 'diff'), qr/^\+int answer\(void\).*43/m, 'Git diffs the working tree');
like(output('tig', '--version'), qr/tig version 2\./i, 'the curses Git browser starts');
like(output('sh', '-c', q{printf 'capabilities\n\n' | git remote-https origin https://localhost/repo}),
     qr/^fetch$/m, 'the Git HTTPS transport loads and advertises its fetch capability');

my $debug = output('gdb', '-nx', '-batch', '-ex', 'break twice', '-ex', 'run',
                   '-ex', 'print n', '-ex', 'continue', './compute');
like($debug, qr/Breakpoint 1, twice .*?\$1 = 21/s, 'GDB stops at a C breakpoint and reads the argument');
like($debug, qr/exited normally/, 'GDB resumes the inferior to normal exit');

write_file('fp-inherit.c', <<'C');
#include <fenv.h>
#include <math.h>
#include <pthread.h>
#include <sys/wait.h>
#include <unistd.h>

static int child_environment(void) {
    volatile double value = 1.25;
    return fegetround() == FE_UPWARD && nearbyint(value) == 2.0
        && fesetround(FE_DOWNWARD) == 0 && nearbyint(value) == 1.0;
}

static void *worker(void *result) {
    *(int *)result = child_environment();
    return NULL;
}

int main(void) {
    pthread_t thread;
    int result = 0, status;
    if (fesetround(FE_UPWARD) || pthread_create(&thread, NULL, worker, &result)
        || pthread_join(thread, NULL) || !result || fegetround() != FE_UPWARD)
        return 1;

    pid_t child = fork();
    if (child == 0)
        _exit(child_environment() ? 0 : 1);
    return child < 0 || waitpid(child, &status, 0) != child || !WIFEXITED(status)
        || WEXITSTATUS(status) != 0 || fegetround() != FE_UPWARD;
}
C
is(system('cc', '-frounding-math', '-fno-builtin-nearbyint', 'fp-inherit.c',
          '-pthread', '-lm', '-o', 'fp-inherit'), 0, 'a floating-point inheritance test builds');
is(system('./fp-inherit'), 0, 'pthreads and fork inherit independent x87 environments');
chdir '/' or die $!;
done_testing;
