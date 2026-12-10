use v5.20;
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Spec;
use lib "$FindBin::Bin/../scripts/lib";
use BootMessage qw(encode_message);

my $image = $ENV{IMAGE} // 'dist/386linux-7.3.0.img';
plan skip_all => 'Build the disk image first or set IMAGE' unless -e $image || exists $ENV{IMAGE};
open my $disk, '<:raw', $image or BAIL_OUT("$image: $!");
sub at {
    my ($offset, $size) = @_;
    seek($disk, $offset, 0) && read($disk, my $bytes, $size) == $size
        or BAIL_OUT("Short read at byte $offset");
    return $bytes;
}
is(unpack('v', at(510, 2)), 0xaa55, 'BIOS boot signature');
isnt(at(0, 440), "\0" x 440, 'MBR contains bootstrap code');
is(sprintf('%08x', unpack('V', at(440, 4))), '38610486', 'MBR disk ID matches bootloader root selection');
my ($boot_active, $boot_type, $boot, $boot_size) = unpack('Cx3Cx3VV', at(446, 16));
my ($root_active, $root_type, $root, $root_size) = unpack('Cx3Cx3VV', at(462, 16));
is_deeply([$boot_active, $boot_type, $root_active, $root_type], [128, 6, 0, 131],
          'active FAT16 and Linux root partition types');
ok($boot > 0 && $boot + $boot_size <= $root, 'partitions ordered and disjoint');
is(($root + $root_size) * 512, -s $image, 'root ends at image boundary');
my $bpb = at($boot * 512, 512);
my ($bytes, $cluster, $reserved, $fats, $entries, $small_count, $fat_size) =
    unpack('x11 v C v C v v x v', $bpb);
is($bytes, 512, 'FAT sector size');
is(unpack('V', substr($bpb, 28, 4)), $boot, 'hidden sector count matches partition offset');
my $count = $small_count || unpack('V', substr($bpb, 32, 4));
is($count, $boot_size, 'FAT spans first partition');
my $data_sectors = $count - $reserved - $fats * $fat_size - int(($entries * 32 + 511) / 512);
ok($cluster && int($data_sectors / $cluster) >= 4085 && int($data_sectors / $cluster) < 65525,
   'cluster count classifies the volume as FAT16');
my $directory = at(($boot + $reserved + $fats * $fat_size) * 512, $entries * 32);
my (%files, %first_cluster);
while (length $directory) {
    my $entry = substr($directory, 0, 32, '');
    my $name = substr($entry, 0, 11);
    $files{$name} = unpack('V', substr($entry, 28, 4));
    $first_cluster{$name} = unpack('v', substr($entry, 26, 2));
}
for ('LDLINUX SYS', 'LDLINUX C32', 'SYSLINUXCFG', 'BOOT    MSG', 'VMLINUZ    ') {
    ok($files{$_}, "FAT root directory contains $_");
}
sub fat_file {
    my ($name) = @_;
    my $id = $first_cluster{$name};
    my $body = '';
    my %seen;
    while (length($body) < $files{$name}) {
        BAIL_OUT("Invalid FAT chain for $name") if $id < 2 || $id >= 2 + int($data_sectors/$cluster) || $seen{$id}++;
        my $lba = $boot + $count - $data_sectors + ($id - 2) * $cluster;
        $body .= at($lba * $bytes, $cluster * $bytes);
        $id = unpack('v', at(($boot + $reserved) * $bytes + 2 * $id, 2));
    }
    return substr($body, 0, $files{$name});
}
my $config = fat_file('SYSLINUXCFG');
my $part_id = sprintf('%08x-02', unpack('V', at(440, 4)));
is(scalar(() = $config =~ /\broot=PARTUUID=\Q$part_id\E\b/g), 2,
   'both BIOS entries identify the actual root partition');
like($config, qr/^DISPLAY\s+boot\.msg\s*$/mi, 'installed boot configuration displays the artwork');
open my $art, '<:raw', "$FindBin::Bin/../image/boot.msg" or die $!;
is(fat_file('BOOT    MSG'), encode_message(do { local $/; <$art> }),
   'the installed boot artwork matches the current VGA and serial renderings');
my $super = at($root * 512 + 1024, 1024);
is(unpack('v', substr($super, 56, 2)), 0xef53, 'ext filesystem signature');
ok(unpack('V', substr($super, 92, 4)) & 4, 'ext4 journal present');
ok(unpack('V', substr($super, 96, 4)) & 64, 'ext4 extents enabled');
is(substr($super, 120, 7), '386ROOT', 'root volume label');
subtest 'the ext4 root contains swap and the runtime files' => sub {
    my ($debugfs) = grep { -x $_ && -f $_ }
        map { File::Spec->catfile($_, 'debugfs') } (File::Spec->path, '/usr/sbin', '/sbin');
    plan skip_all => 'requires e2fsprogs debugfs' unless $debugfs;
    local $ENV{LC_ALL} = 'C';
    my $filesystem = File::Spec->rel2abs($image) . '?offset=' . ($root * 512);
    my $inspect = sub {
        open my $pipe, '-|', $debugfs, '-R', $_[0], $filesystem or die "Start debugfs: $!";
        my $text = do { local $/; <$pipe> } // '';
        close $pipe or die "debugfs failed: $?";
        return $text;
    };
    my $stat = $inspect->('stat /swapfile');
    like($stat, qr/Type:\s+regular\s+Mode:\s+0600\b/, 'swap is a private regular file');
    like($stat, qr/User:\s+0\s+Group:\s+0\b/, 'root owns the swap file');
    like($stat, qr/\bSize:\s+67108864\b/, 'swap file is exactly 64 MiB');

    # Walk the logical ranges, including the last page. A file can have the
    # right size and signature but still be rejected by swapon due to holes.
    my ($next, $first_block) = (0, undef);
    for my $line (split /\n/, $inspect->('extents -l /swapfile')) {
        next unless $line =~ /^\s*\d+\/\s*\d+\s+\d+\/\s*\d+\s+(\d+)\s+-\s+(\d+)\s+(\d+)\s+-\s+\d+\s+\d+\s*$/;
        last unless $1 == $next;
        $first_block //= $3;
        $next = $2 + 1;
    }
    is($next, 16384, 'all 16384 logical blocks have initialized, hole-free extents');
    if (defined $first_block) {
        my $page = at($root * 512 + $first_block * 4096, 4096);
        is_deeply([unpack('x1024 VV', $page)], [1, 16383], 'swap header covers all i386 pages');
        is(substr($page, -10), 'SWAPSPACE2', 'Linux swap signature at the end of the header page');
    }
    like($inspect->('stat /etc/ld.so.cache'), qr/Type:\s+regular\b.*?\bSize:\s*[1-9]\d*/s,
         'dynamic loader cache is prebuilt in the root volume');
    like($inspect->('stat /usr/bin/sh'), qr/Fast link dest: "dash"/,
         'the merged system shell points to Dash');
};
done_testing();
