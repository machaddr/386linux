#!/usr/bin/perl
# SPDX-License-Identifier: GPL-2.0-or-later
use v5.20;
use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::More;
my $work = tempdir('386linux-modern-XXXXXXXX', TMPDIR => 1, CLEANUP => 1);
chdir $work or die $!;
sub put {
    open my $f, '>', $_[0] or die $!;
    print {$f} $_[1] or die $!;
    close $f or die $!;
}
sub run { is(system(@_), 0, join(' ', @_)) }
put('CMakeLists.txt', <<'CMAKE');
cmake_minimum_required(VERSION 3.22)
project(native386 LANGUAGES C CXX)
enable_testing()
set(CMAKE_CXX_STANDARD 17)
find_package(fmt REQUIRED)
find_package(GTest REQUIRED)
find_package(Catch2 3 REQUIRED)
find_package(doctest REQUIRED)
find_package(unity REQUIRED)
find_package(libuv REQUIRED)
find_package(cmocka REQUIRED)

add_executable(format format.cpp)
target_link_libraries(format PRIVATE fmt::fmt)
add_executable(google google.cpp)
target_link_libraries(google PRIVATE GTest::gmock_main)
add_executable(catch_probe catch.cpp)
target_link_libraries(catch_probe PRIVATE Catch2::Catch2WithMain)
add_executable(doctest_probe doctest.cpp)
target_link_libraries(doctest_probe PRIVATE doctest::doctest)
# This translation unit embeds the test runner. Save compiler time in the guest.
target_compile_options(doctest_probe PRIVATE -O0)
add_executable(unity_probe unity.c)
target_link_libraries(unity_probe PRIVATE unity::framework libuv::uv)
add_executable(cmocka_probe cmocka.c)
target_link_libraries(cmocka_probe PRIVATE cmocka::cmocka)

foreach(probe format google catch_probe doctest_probe unity_probe cmocka_probe)
    add_test(NAME ${probe} COMMAND ${probe})
endforeach()
CMAKE
put('format.cpp', <<'CPP');
#include <fmt/format.h>
#include <cstdlib>
int main() {
    const auto rounded = fmt::format("{:.3a}", 1.9999999999999999999L);
    const auto rounded14 = fmt::format("{:.14a}", 1.9999999999999999999L);
    return fmt::format("{}",386) != "386" ||
           fmt::format("{:.2f}",1.5L) != "1.50" ||
           std::strtold(rounded.c_str(),nullptr) != 2.0L ||
           std::strtold(rounded14.c_str(),nullptr) != 2.0L;
}
CPP
put('google.cpp', "#include <gmock/gmock.h>\nTEST(Processor,Family){EXPECT_THAT(386, testing::Eq(300+86));}\n");
put('catch.cpp', "#include <catch2/catch_test_macros.hpp>\nTEST_CASE(\"family\"){REQUIRE(386==300+86);}\n");
put('doctest.cpp', "#define DOCTEST_CONFIG_IMPLEMENT_WITH_MAIN\n#include <doctest/doctest.h>\nTEST_CASE(\"family\"){CHECK(386==300+86);}\n");
put('unity.c', <<'C');
#include <unity.h>
#include <uv.h>
#include <uthash.h>
struct item { int id; UT_hash_handle hh; };
void setUp(void) {}
void tearDown(void) {}
static void check_runtime(void) {
    struct item entry={.id=386}, *table=NULL, *found=NULL;
    HASH_ADD_INT(table,id,&entry);
    int key=386;
    HASH_FIND_INT(table,&key,found);
    TEST_ASSERT_EQUAL_PTR(&entry,found);
    TEST_ASSERT_EQUAL_INT(0,uv_loop_close(uv_default_loop()));
    HASH_DEL(table,&entry);
}
int main(void) { UNITY_BEGIN(); RUN_TEST(check_runtime); return UNITY_END(); }
C
put('cmocka.c', <<'C');
#include <cmocka.h>
#include <cmocka_version.h>
static void check_family(void **state) {
    (void)state;
    assert_int_equal(386, 300+86);
}
int main(void) {
    const struct CMUnitTest tests[] = { cmocka_unit_test(check_family) };
    return cmocka_run_group_tests(tests, NULL, NULL);
}
C
local $ENV{CCACHE_DIR} = "$work/cache";
is($ENV{CMAKE_GENERATOR}, 'Ninja', 'the native console defaults to Ninja');
is($ENV{CMAKE_BUILD_TYPE}, 'MinSizeRel', 'the native console defaults to size optimization');
is($ENV{CMAKE_BUILD_PARALLEL_LEVEL}, '1', 'the native console limits builds to one worker');
run('ccache', '--zero-stats');
run('cmake', '-S', '.', '-B', 'build',
    '-DCMAKE_CXX_FLAGS=--param=ggc-min-expand=10 --param=ggc-min-heapsize=4096',
    '-DCMAKE_C_COMPILER_LAUNCHER=ccache', '-DCMAKE_CXX_COMPILER_LAUNCHER=ccache');
run('cmake', '--build', 'build');
run('ctest', '--test-dir', 'build', '--output-on-failure');
run('cmake', '--build', 'build', '--target', 'clean');
run('cmake', '--build', 'build');
open my $stats, '-|', 'ccache', '--print-stats' or die $!;
my %stats = map { split /\s+/, $_, 2 } <$stats>;
close $stats or die $!;
ok(($stats{direct_cache_hit} // 0) + ($stats{preprocessed_cache_hit} // 0) >= 6,
   'ccache returns cached target C and C++ objects');
put('meson.build', "project('meson386','c')\nexecutable('meson386','meson.c')\n");
put('meson.c', "int main(void){return 0;}\n");
run('meson', 'setup', 'meson-out', '--buildtype=minsize', '--wrap-mode=nofallback');
run('meson', 'compile', '-C', 'meson-out', '-j1');
run('./meson-out/meson386');
run('git', 'init', '-q');
put('debugger.vim', <<'VIM');
set nomore
" Exercise the shipped C++ linter, symbol outline and Git integrations.
call writefile(['int broken( { return 386; }'], 'lint.cpp')
edit lint.cpp
CCheck
let attempts = 0
while empty(getloclist(0)) && attempts < 600
  sleep 100m
  let attempts += 1
endwhile
call assert_false(empty(getloclist(0)), 'ALE reports native C++ compiler diagnostics')
edit meson.c
COutline
call assert_equal('tagbar', &filetype, 'Tagbar opens the C symbol outline')
COutline
Git
let attempts = 0
while &filetype !=# 'fugitive' && attempts < 100
  sleep 100m
  let attempts += 1
endwhile
call assert_equal('fugitive', &filetype, 'Fugitive opens the native Git status view')
enew!
execute 'CDebug' fnameescape($VIM_IDE_EXE)
let attempts = 0
while exists(':Run') != 2 && attempts < 300
  sleep 100m
  let attempts += 1
endwhile
call assert_equal(2, exists(':Run'), 'Termdebug installed its debugger controls')
call assert_true(get(g:, 'termdebug_is_running', 0), 'GDB is running inside Vim')
if exists(':Gdb') == 2
  Gdb
  call term_sendkeys(bufnr(), "quit\r")
endif
let attempts = 0
while get(g:, 'termdebug_is_running', 0) && attempts < 100
  sleep 100m
  let attempts += 1
endwhile
call assert_false(get(g:, 'termdebug_is_running', 0), 'GDB exits cleanly')
if !empty(v:errors)
  call writefile(v:errors, 'vim-debug-errors')
  cquit
endif
qa!
VIM
local $ENV{VIM_IDE_EXE} = "$work/meson-out/meson386";
my $vim_ok = run('vim', '-u', '/etc/vimrc', '-i', 'NONE', '-n', '-es',
                 '-V1vim-debug-log', '-S', 'debugger.vim');
if (!$vim_ok && -e 'vim-debug-log') {
    open my $log, '<', 'vim-debug-log' or die $!;
    diag(do { local $/; <$log> });
}
if (-e 'vim-debug-errors') {
    open my $errors, '<', 'vim-debug-errors' or die $!;
    diag(do { local $/; <$errors> });
}
run('df', '-k', '.');
run('du', '-sk', '.');
run('python3', '-m', 'venv', 'env') or
    run('env/bin/python', '-m', 'ensurepip', '--upgrade', '--default-pip', '--verbose');
run('env/bin/python', '-m', 'pip', '--version');
chdir '/' or die $!;
done_testing;
