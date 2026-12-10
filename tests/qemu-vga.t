use v5.20;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Temp qw(tempdir);
use IPC::Open2;
use JSON::PP qw(encode_json decode_json);
use Test::More;
use Time::HiRes qw(sleep);

plan skip_all => 'Set BOOT_TEST=1 to run QEMU' unless $ENV{BOOT_TEST};
my $image = abs_path($ENV{IMAGE} // 'dist/386linux-7.3.0.img');
-f $image or BAIL_OUT('Missing release image');
my $tmp = tempdir(TMPDIR => 1, CLEANUP => 1);
my $pid = open2(my $out, my $in, 'qemu-system-i386', '-machine', 'pc',
    '-accel', 'tcg,tb-size=32,thread=single',
    '-cpu', '486', '-m', $ENV{GUEST_RAM} // '16M', '-display', 'none', '-nic', 'none',
    '-monitor', 'none', '-qmp', 'stdio', '-serial', 'none', '-no-reboot',
    '-snapshot', '-drive', "file=$image,format=raw,if=ide");
END { if ($pid) { kill 'TERM', $pid; waitpid $pid, 0 } }
my $waiting_for = 'QEMU monitor';
local $SIG{ALRM} = sub { die "VGA boot test timed out at: $waiting_for\n" };
alarm($ENV{BOOT_TIMEOUT} // 120);
my $greeting = <$out> // die 'QEMU exited before its monitor opened';
exists decode_json($greeting)->{QMP} or die "Unexpected QEMU greeting: $greeting";

sub qmp {
    my ($command, %args) = @_;
    print {$in} encode_json({execute => $command, arguments => \%args}), "\n";
    while (my $line = <$out>) {
        my $reply = decode_json($line);
        die "$command: $reply->{error}{desc}" if $reply->{error};
        return $reply->{return} if exists $reply->{return};
    }
    die "QEMU exited during $command";
}
qmp('qmp_capabilities');

sub key {
    my ($key) = @_;
    my $result = qmp('human-monitor-command', 'command-line' => "sendkey $key 10");
    die "sendkey $key: $result" if length $result;
    sleep 0.025;
}

sub command {
    my ($text) = @_;
    my %keys = (' ' => 'spc', '/' => 'slash', '-' => 'minus', '{' => 'shift-bracket_left',
                '}' => 'shift-bracket_right', ',' => 'comma', ';' => 'semicolon',
                '.' => 'dot', "'" => 'apostrophe', '>' => 'shift-dot',
                '(' => 'shift-9', ')' => 'shift-0', '*' => 'shift-8',
                '$' => 'shift-4', '?' => 'shift-slash');
    key($keys{$_} // $_) for split //, $text;
    key('ret');
}

# vgacon can scroll its visible page through the 32 KiB color text aperture.
# Each wait looks for a fresh command result, independent of the page origin.
sub wait_text {
    my ($pattern, $description) = @_;
    $waiting_for = $description;
    for (;;) {
        qmp('pmemsave', val => 0xb8000, size => 32768, filename => "$tmp/vga");
        open my $buf, '<:raw', "$tmp/vga" or die $!;
        my $bytes = do { local $/; <$buf> };
        my $text = join '', unpack('(ax)*', $bytes);
        if ($text =~ $pattern) {
            my $cells = substr($bytes, 2 * $-[0], 2 * ($+[0] - $-[0]));
            pass($description);
            return $cells;
        }
        sleep 0.2;
    }
}

wait_text(qr/boot: /, 'BIOS loader is waiting for a boot selection');
key('ret');
wait_text(qr/386linux:~# /, 'default local entry opened a VGA login shell');
command('dmesg -n 3');
command('stty size');
wait_text(qr/25 80 +386linux:~# /, 'the active tty reports 25 rows and 80 columns');
command('mkdir /tmp/fit; cd /tmp/fit; touch {a,b,c,d}xxxxxxxxxxxxxxxxx');
command('ls -x');
wait_text(qr/ax{17}  bx{17}  cx{17}  dx{17}  386linux:/,
          'GNU ls displays all four columns of the listing on one screen row');
command('mkdir folder; touch program; chmod 755 program; ln -s program pointer');
command('ls -d folder pointer program');
my $listing = wait_text(qr/folder  pointer  program +386linux:/, 'interactive ls displays directories, links and executables');
my @colors = unpack('(xC)*', $listing);
is_deeply([@colors[0, 8, 17]], [11, 13, 10], 'ls uses bright cyan, magenta and green VGA attributes');

command('nano');
wait_text(qr/\^G Help[^\x00]{45,65}\^C Location {1,8}\^X Exit[^\x00]{45,65}\^- Go To Line/,
          'nano displays both complete rows of shortcuts through the rightmost labels');
my $ppm = $ENV{VGA_NANO_PPM} // "$tmp/nano.ppm";
qmp('screendump', filename => $ppm);
open my $screen, '<:raw', $ppm or die $!;
is(scalar <$screen>, "P6\n", 'QEMU captured the VGA raster');
is(scalar <$screen>, "640 400\n", 'the active display fits all 80 text columns inside 640 pixels');
key('ctrl-x');
command('echo shell-returned');
wait_text(qr/echo shell-returned +shell-returned +386linux:/, 'nano exits back to a working shell');
command("echo 'int main() {}' >vim-test.c");
command('vim vim-test.c; echo vim-closed');
my $code = wait_text(qr/int main\(\) \{\} {67}~ {79}~/, 'Vim draws the C buffer on the VGA screen');
my @attributes = unpack('(xC)*', $code);
my %colors = map { $attributes[$_] => 1 } (0, 4, 8);
is(scalar keys %colors, 3, 'the type, function and punctuation have distinct VGA colors');
key('i');
command('/* edited */');
key('esc');
key('shift-semicolon');
command('wq');
wait_text(qr/vim-closed +386linux:\/tmp\/fit# /, 'Vim exits to the shell after writing the file');
command('cat vim-test.c');
wait_text(qr/cat vim-test\.c +\/\* edited \*\/ +int main\(\) \{\} +386linux:/,
          'Vim saves a keyboard edit to the C file and returns to the shell');

command('mkdir /tmp/mcleft /tmp/mcright; echo marker > /tmp/mcleft/marker');
command('mc /tmp/mcleft /tmp/mcright; echo mc-closed');
wait_text(qr/1Help +2Menu +3View +4Edit +5Copy/, 'Midnight Commander draws its panel interface');
key('home');
key('down');
key('f5');
wait_text(qr/Copy file/, 'Midnight Commander opens its copy dialog');
key('ret');
sleep 1;
key('f10');
wait_text(qr/mc-closed +386linux:/, 'Midnight Commander exits back to the VGA shell');
command('cmp /tmp/mcleft/marker /tmp/mcright/marker; echo copy-status-$?');
wait_text(qr/copy-status-0 +386linux:/, 'Midnight Commander copied the selected file');
done_testing();
