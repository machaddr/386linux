use v5.16;
use strict;
use warnings;
use Cwd qw(abs_path);
use Digest::SHA ();
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin qw($RealBin);
use Test::More;

my $tmp = tempdir(CLEANUP => 1);
my $root = abs_path("$RealBin/..");
my $project = "$tmp/project";
my $work = "$tmp/build with spaces";
make_path("$project/scripts", "$project/kernel/policy", "$work/cache", "$tmp/bin");
copy("$root/scripts/kernel-update.pl", "$project/scripts/kernel-update.pl") or die $!;
copy("$root/kernel/policy/era.paths", "$project/kernel/policy/era.paths") or die $!;
my @update = ($^X, "$project/scripts/kernel-update.pl", '--work-dir', $work);

sub put {
    my ($file, $content) = @_;
    open my $fh, '>', $file or die "$file: $!";
    print {$fh} $content or die $!;
    close $fh or die $!;
}
sub text_of {
    open my $fh, '<', $_[0] or die $!;
    local $/;
    return <$fh>;
}

my $pins = '';
for my $v ('3.7.10', '7.0.14', '7.3') {
    my $dir = "$tmp/linux-$v";
    make_path(map { "$dir/$_" } qw(arch/x86 arch/arm64 drivers/usb drivers/ata sound));
    put("$dir/Makefile", $v eq '7.3' ? "VERSION = 7\nPATCHLEVEL = 3\nSUBLEVEL = 0\n" : "# $v\n");
    put("$dir/Kconfig", "\n");
    put("$dir/arch/x86/Kconfig.cpu", $v eq '3.7.10' ? "config M386\n" :
                                      $v eq '7.0.14' ? "config M486\n" : "config M586\n");
    put("$dir/arch/x86/boot.S", "# retained\n");
    put("$dir/arch/arm64/entry.S", "# removed\n");
    put("$dir/drivers/usb/usb.c", "# removed\n");
    put("$dir/drivers/usb/Kconfig", "# retained\n");
    put("$dir/drivers/usb/usb.h", "# retained\n");
    put("$dir/drivers/ata/pata_legacy.c", "# retained\n");
    put("$dir/drivers/ata/ahci.c", "# outside the release driver profile\n");
    my $name = "linux-$v.tar.xz";
    system('tar', '-C', $tmp, '-cJf', "$work/cache/$name", "linux-$v") == 0 or die 'tar';
    open my $fh, '<:raw', "$work/cache/$name" or die $!;
    $pins .= Digest::SHA->new(256)->addfile($fh)->hexdigest . "  $name\n";
}
put("$project/kernel/policy/releases.sha256", $pins);
my $profile = "$project/kernel/policy/drivers-7.3.keep";
put($profile, "drivers/ata/pata_legacy.c\ndrivers/block/loop.c\n");
# Exercise online release selection without relying on the current stable version.
put("$tmp/bin/curl", <<'CURL');
#!/usr/bin/env perl
use strict;
use warnings;
exit 9 unless $ARGV[-1] eq 'https://www.kernel.org/releases.json';
print '{"latest_stable":{"version":"7.3"}}';
CURL
chmod 0755, "$tmp/bin/curl" or die $!;
local $ENV{PATH} = "$tmp/bin:$ENV{PATH}";

is(system(@update, '--latest'), 0, 'prepare latest release from pinned test archives');
my $out = "$work/linux-7.3";
my $tree = "$out/source";
is(text_of("$out/reports/pruned.txt"), "arch/arm64/entry.S\ndrivers/ata/ahci.c\ndrivers/usb/usb.c\n",
   'stable manifest enumerates exactly the removed files');
ok(!-e "$tree/arch/arm64/entry.S" && !-e "$tree/drivers/usb/usb.c", 'implementations removed');
ok(-f "$tree/arch/x86/boot.S" && -f "$tree/drivers/ata/pata_legacy.c", 'period drivers remain');
ok(-f "$tree/drivers/usb/Kconfig" && -f "$tree/drivers/usb/usb.h", 'Kconfig and headers remain');
for my $v ('3.7.10', '7.0.14') {
    ok(-f "$out/baselines/linux-$v/drivers/usb/usb.c", "baseline $v is pristine");
    my $cpu = $v eq '3.7.10' ? 'i386' : 'i486';
    my $diff = "$out/reports/$cpu-$v-to-7.3";
    is(system('gzip', '-t', "$diff.patch.gz"), 0, "full $cpu diff is valid gzip");
    like(text_of("$diff.cpu.patch"), qr/^\+config M586$/m, "focused $cpu diff points forward");
}
is(system(@update, '--version', '7.3.0'), 0, 'same release pin reused');
put("$project/scripts/build-kernel.sh", <<'BUILD');
set -eu
test -f "$1/drivers/ata/pata_legacy.c"
test ! -e "$1/drivers/ata/ahci.c"
mkdir -p "$2"
printf '%s\n' "$1" > "$2/input"
BUILD
my $candidate = "$tmp/candidate build";
is(system(@update, '--latest', '--build-dir', $candidate), 0, 'updater can build the prepared latest candidate');
is(text_of("$candidate/input"), "$tree\n", 'builder uses the pruned candidate tree');
my $changed_pins = $pins;
$changed_pins =~ s/^[0-9a-f]{64}(  linux-7\.3\.tar\.xz)$/'0' x 64 . $1/me;
put("$project/kernel/policy/releases.sha256", $changed_pins);
ok(system(@update, '--version', '7.3.0') != 0, 'changed archive pin invalidates a prepared release');
put("$project/kernel/policy/releases.sha256", $pins);
put($profile, text_of($profile) . "drivers/ata/ahci.c\n");
ok(system(@update, '--version', '7.3.0') != 0, 'changed driver selection invalidates the prepared snapshot');
ok(system(@update, '--version', '../7.3') != 0, 'invalid version rejected');
my $bad = "$tmp/corrupt";
make_path("$bad/cache");
put("$bad/cache/linux-3.7.10.tar.xz", "corrupt cache\n");
ok(system(@update, '--work-dir', $bad) != 0, 'cached archive verified before use');
ok(!-e "$bad/linux-7.3", 'failed candidate remains unpublished');
done_testing();
