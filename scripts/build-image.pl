#!/usr/bin/env perl
use v5.20;
use strict;
use warnings;
use Digest::SHA;
use Fcntl qw(O_CREAT O_EXCL O_WRONLY);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use FindBin;
use lib "$FindBin::RealBin/lib";
use BootMessage qw(encode_message);
use MergedUsr qw(merge_usr);
use Getopt::Long qw(GetOptions);

use constant {
    SECTOR      => 512,
    HEADS       => 16,
    TRACK       => 63,
    BOOT_START  => 63,
    BOOT_LENGTH => 66528,  # 66 complete 16-head, 63-sector cylinders
    DISK_ID     => 0x38610486,  # MBR PARTUUID prefix used by image/syslinux.cfg
    X86_PAGE    => 4096,
    SWAP_MIB    => 64,
    LOADER_HASH => '26d3986d2bea109d5dc0e4f8c4822a459276cf021125e8c9f23c3cca5d8c850e',
};

my $project = "$FindBin::RealBin/..";
my ($kernel, $root, $output, $modules, $help);
my $mib = 1152;
my $cache = "$project/build/downloads";
my $usage = "Usage: perl $0 --kernel bzImage --modules DIR --rootfs DIR --output FILE.img [--size-mib $mib] [--cache DIR]\n";
GetOptions('kernel=s' => \$kernel, 'rootfs=s' => \$root, 'output=s' => \$output,
           'modules=s' => \$modules, 'size-mib=i' => \$mib, 'cache=s' => \$cache, 'help' => \$help) or die $usage;
if ($help) { print $usage; exit 0; }
die $usage unless defined $kernel && defined $root && defined $output && defined $modules && !@ARGV;
die "Root filesystem needs /etc/fstab\n" unless -f "$root/etc/fstab";
die "Output must be a regular image file\n" if -l $output || (-e $output && !-f $output);
my $cylinder = TRACK * HEADS;
my $sectors = int($mib * 2048 / $cylinder) * $cylinder;
my $root_start = int((BOOT_START + BOOT_LENGTH + $cylinder - 1) / $cylinder) * $cylinder;
my $root_length = $sectors - $root_start;
die "Disk must accommodate both filesystems within the MBR address space\n"
    unless $root_length >= 32768 && $sectors <= 0xffffffff;

sub run {
    system { $_[0] } @_;
    die "@_ failed (status $?)\n" if $? != 0;
}

sub read_header {
    my ($path, $size) = @_;
    open my $fh, '<:raw', $path or die "$path: $!";
    read($fh, my $data, $size) == $size or die "Short read from $path\n";
    return $data;
}

sub sha256_file {
    open my $fh, '<:raw', $_[0] or die "$_[0]: $!";
    return Digest::SHA->new(256)->addfile($fh)->hexdigest;
}

sub create_swapfile {
    my ($path) = @_;
    sysopen(my $fh, $path, O_WRONLY | O_CREAT | O_EXCL, 0600)
        or die "Create $path: $!";
    binmode $fh or die "Set binary mode on $path: $!";
    # mke2fs -d can turn an allocated all-zero page into a hole. A marker
    # in each 4 KiB block keeps every swap page mapped in the ext4 image.
    my $page = "\0" x (X86_PAGE - 1) . "\x01";
    my $chunk = $page x (1024 * 1024 / X86_PAGE);
    for (1 .. SWAP_MIB) {
        print {$fh} $chunk or die "Write $path: $!";
    }
    close $fh or die "Close $path: $!";
    chmod 0600, $path or die "Set swapfile permissions on $path: $!";
    run('mkswap', '--pagesize', X86_PAGE, $path);
}

sub install_message {
    my ($fat, $work) = @_;
    my $path = "$project/image/boot.msg";
    my $art = read_header($path, -s $path);
    open my $msg, '>:raw', "$work/boot.msg" or die "Create boot message: $!";
    print {$msg} encode_message($art) or die $!;
    close $msg or die "Close boot message: $!";
    run('mcopy', '-i', $fat, "$work/boot.msg", '::boot.msg');
}

sub install_loader {
    my ($fat, $work) = @_;
    my $release = 'syslinux-6.03';
    my $archive = "$cache/$release.tar.xz";
    make_path($cache);
    unless (-f $archive) {
        my ($fh, $tmp) = tempfile('.loader-XXXXXX', DIR => $cache, UNLINK => 1);
        close $fh or die $!;
        run('curl', '--fail', '--location', '--proto', '=https', '--proto-redir', '=https',
            '--connect-timeout', '15', '--speed-limit', '512', '--speed-time', '45',
            '--retry', '3', '--output', $tmp,
            "https://cdn.kernel.org/pub/linux/utils/boot/syslinux/6.xx/$release.tar.xz");
        die "SYSLINUX download checksum mismatch\n" unless sha256_file($tmp) eq LOADER_HASH;
        rename $tmp, $archive or die "Publishing $archive: $!";
    }
    die "SYSLINUX checksum mismatch in $archive\n" unless sha256_file($archive) eq LOADER_HASH;
    run('tar', '-xJf', $archive, '-C', $work);
    my $src = "$work/$release";
    my $bios = "$src/bios";
    run('make', '-C', "$bios/libinstaller", '-f', "$src/libinstaller/Makefile",
        "SRC=$src/libinstaller", "OBJ=$bios/libinstaller", 'installer');
    run('make', '-B', '-C', "$bios/mtools", '-f', "$src/mtools/Makefile",
        "SRC=$src/mtools", "OBJ=$bios/mtools", "objdir=$bios", "MAKEDIR=$src/mk",
        'CC=cc -std=gnu17 -fcommon', 'installer');
    run("$bios/mtools/syslinux", '--install', '--stupid', $fat);
    my $mbr = "$bios/mbr/mbr.bin";
    die "Unexpected MBR code size\n" unless -s $mbr && -s $mbr <= 440;
    return read_header($mbr, -s $mbr);
}

sub chs {
    my ($lba) = @_;
    my $cyl = int($lba / $cylinder);
    return pack('C3', HEADS - 1, 255, 255) if $cyl > 1023;
    my $head = int(($lba % $cylinder) / TRACK);
    return pack('C3', $head, ($lba % TRACK + 1) | (($cyl >> 8) << 6), $cyl & 255);
}

sub partition {
    my ($start, $length, $type, $active) = @_;
    return pack('Ca3Ca3VV', $active, chs($start), $type, chs($start + $length - 1), $start, $length);
}

sub copy_partition {
    my ($disk, $part, $lba) = @_;
    seek $disk, $lba * SECTOR, 0 or die "Image seek: $!";
    open my $in, '<:raw', $part or die "$part: $!";
    while (1) {
        my $n = read $in, my $chunk, 1024 * 1024;
        die "Reading $part: $!" unless defined $n;
        last unless $n;
        print {$disk} $chunk or die "Image write: $!";
    }
}

my $header = read_header($kernel, 0x240);
die "Missing Linux x86 bzImage boot header in $kernel\n" unless
    substr($header, 0x1fe, 2) eq "\x55\xaa" && substr($header, 0x202, 4) eq 'HdrS'
    && (ord(substr($header, 0x211, 1)) & 1);
my $work = tempdir('386linux-image-XXXXXX', TMPDIR => 1, CLEANUP => 1);
my $boot = "$work/boot.fat";
my $ext = "$work/root.ext4";
my $staging = "$work/rootfs";
make_path($staging);
run('cp', '-a', '--reflink=auto', "$root/.", $staging);
merge_usr($staging);
die "Root filesystem needs an executable /sbin/init\n"
    unless -f "$staging/usr/sbin/init" && -x "$staging/usr/sbin/init";
# Cache guest library paths after the merge. Leave package-owned SONAME links intact.
run("$staging/usr/sbin/ldconfig", '-r', $staging, '-i', '-X');
die "Missing target library cache\n" unless -s "$staging/etc/ld.so.cache";
my $version_offset = 512 + unpack('v', substr($header, 0x20e, 2));
my $release_header = read_header($kernel, $version_offset + 160);
my ($release) = substr($release_header, $version_offset) =~ /\A([0-9][\w.+-]+)[\x00 ]/;
die "Missing module index for the selected kernel\n" unless $release &&
    -s "$modules/lib/modules/$release/modules.dep";
make_path("$staging/usr/lib/modules/$release");
run('cp', '-a', '--reflink=auto', "$modules/lib/modules/$release/.", "$staging/usr/lib/modules/$release");
create_swapfile("$staging/swapfile");
# All distribution-owned files are installed as root, including on a host
# building an image under fakeroot. Preserve modes and symbolic links.
run('chown', '-hR', '0:0', $staging);
run('mkfs.fat', '--invariant', '-C', '-F', '16', '-S', SECTOR, '-g', HEADS . '/' . TRACK,
    '-h', BOOT_START, '-D', '128', '-n', '386BOOT', $boot, BOOT_LENGTH / 2);
my $mbr = install_loader($boot, $work);
run('mcopy', '-i', $boot, $kernel, '::vmlinuz');
run('mcopy', '-i', $boot, "$project/image/syslinux.cfg", '::syslinux.cfg');
install_message($boot, $work);
run('fsck.fat', '-n', $boot);

open my $volume, '>:raw', $ext or die "$ext: $!";
truncate $volume, $root_length * SECTOR or die "Sizing root filesystem: $!";
close $volume or die $!;
# Pin the ext4 features so host mke2fs.conf cannot introduce incompatible ones.
run('mke2fs', '-q', '-F', '-t', 'ext4', '-b', '4096', '-I', '256', '-i', '16384',
    '-O', 'none,has_journal,extent,filetype,sparse_super,large_file,dir_index',
    '-E', 'lazy_itable_init=0,lazy_journal_init=0,root_owner=0:0',
    '-m', '1', '-L', '386ROOT', '-d', $staging, $ext);
run('e2fsck', '-fn', $ext);
make_path(dirname($output));
my ($disk, $partial) = tempfile('.386linux-XXXXXX', DIR => dirname($output), UNLINK => 1);
binmode $disk;
my $table = partition(BOOT_START, BOOT_LENGTH, 0x06, 0x80) . partition($root_start, $root_length, 0x83, 0);
print {$disk} pack('a440Vx2a64v', $mbr, DISK_ID, $table, 0xaa55) or die "Writing MBR: $!";
copy_partition($disk, $boot, BOOT_START);
copy_partition($disk, $ext, $root_start);
close $disk or die "Closing image: $!";
chmod 0644, $partial or die "Setting image permissions: $!";
rename $partial, $output or die "Publishing $output: $!";
printf "%s (%d bytes, %d/%d/%d CHS)\n", $output, $sectors * SECTOR, $sectors / $cylinder, HEADS, TRACK;
