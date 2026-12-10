use strict;
use warnings;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/../scripts/lib";
use MergedUsr qw(merge_usr);
use Test::More;

plan skip_all => 'requires Unix symlink semantics' if $^O eq 'MSWin32';
sub stage {
    my $root = tempdir(CLEANUP => 1);
    make_path(map { "$root/$_" } qw(bin usr/bin sbin usr/sbin lib/driver usr/lib etc));
    return $root;
}
sub put {
    my ($path, $contents, $mode) = @_;
    open my $f, '>', $path or die $!;
    print {$f} $contents;
    close $f or die $!;
    chmod($mode // 0644, $path) or die $!;
}
sub link_to { symlink($_[0], $_[1]) or die "symlink $_[1]: $!" }

my $root = stage();
put("$root/usr/bin/bash", 'shell', 0755);
link_to('../usr/bin/bash', "$root/bin/bash");
link_to('bash', "$root/bin/sh");
put("$root/usr/bin/kmod", 'kmod', 0755);
link_to('../usr/bin/kmod', "$root/sbin/modprobe");
link_to('../bin/kmod', "$root/usr/sbin/modprobe");
put("$root/lib/loader", 'loader');
link_to('/lib/loader', "$root/usr/lib/loader");
put("$root/etc/device.conf", 'device');
link_to('../../etc/device.conf', "$root/lib/driver/conf");
put("$root/lib/runtime.so.1", 'shared');
put("$root/usr/lib/runtime.so.1.2", 'shared');
link_to('/usr/lib/runtime.so.1.2', "$root/usr/lib/runtime.so.1");
merge_usr($root);
merge_usr($root);
for my $dir (qw(bin sbin lib)) {
    is(readlink("$root/$dir"), "usr/$dir", "root $dir is a relative link to /usr");
    ok(-d "$root/usr/$dir" && !-l "$root/usr/$dir", "/usr/$dir is a real directory");
}
ok(-x "$root/bin/sh" && -x "$root/usr/bin/bash", 'the legacy shell alias survives');
is(readlink("$root/sbin/modprobe"), '../bin/kmod', 'equivalent module-tool links are coalesced');
ok(-f "$root/usr/lib/loader" && !-l "$root/usr/lib/loader", 'reverse compatibility links become files');
is(readlink("$root/usr/lib/runtime.so.1"), '/usr/lib/runtime.so.1.2', 'equivalent SONAME link preserved');
ok(-f "$root/lib/driver/conf", 'nested relative link still reaches its original destination');

for my $case (qw(contents mode links)) {
    my $tree = stage();
    if ($case eq 'links') {
        link_to('x', "$tree/bin/tool");
        link_to('y', "$tree/usr/bin/tool");
    } else {
        put("$tree/bin/tool", 'first', 0755);
        put("$tree/usr/bin/tool", $case eq 'contents' ? 'second' : 'first', $case eq 'mode' ? 0644 : 0755);
    }
    eval { merge_usr($tree) };
    like($@, qr{Conflicting (files|links): /bin/tool}, "conflicting $case reported with path");
    ok(-e "$tree/usr/bin/tool" || -l "$tree/usr/bin/tool", 'existing provider preserved');
}

my $legacy = stage();
put("$legacy/runtime.c", 'int gcc_runtime_probe(void) { return 386; }');
my $debug = "$legacy/usr/lib/libgcc_s.so.1";
my $stripped = "$legacy/lib/libgcc_s.so.1";
system('cc', '-shared', '-fPIC', '-g', "$legacy/runtime.c", '-o', $debug) == 0 or die 'build fixture';
system('strip', '--strip-unneeded', '-o', $stripped, $debug) == 0 or die 'strip fixture';
chmod 0755, $stripped or die $!;
chmod 0644, $debug or die $!;
my $size = -s $stripped;
merge_usr($legacy);
is(-s $debug, $size, 'old debug duplicate is verified and the stripped GCC runtime survives');
done_testing();
