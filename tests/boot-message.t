use v5.20;
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../scripts/lib";
use BootMessage qw(encode_message);
use Test::More;

open my $msg, '<:raw', "$FindBin::Bin/../image/boot.msg" or die $!;
my @lines = <$msg>;
s/\r?\n\z// for @lines;
ok(@lines <= 20, 'artwork leaves room for the loader banner and boot prompt on an 80x25 display');
ok(!grep(/[^ -~]|.{80}/, @lines), 'all artwork fits in printable single-width ASCII');
my $art = join "\n", @lines;
like($art, qr/386Linux/, 'plain text names the distribution');
like($art, qr/serial \+ Enter.*COM1.*9600.*8N1/, 'serial boot instructions include terminal settings');
my $encoded = encode_message("$art\n");
my ($vga, $serial) = $encoded =~ /\A\x13(.*)\x0f07\x14(.*)\x17\z/s;
ok(defined $serial, 'returns to normal output and restores the loader pen');
$serial =~ s/\n\e\[80D/\n/g;
my @visible = @lines;
tr/386/###/ for grep { /\|/ } @visible;
is($serial, join('', map { "$_\n" } @visible), 'VT100 shows the complete plain-text artwork');
my ($column, $row, $colour) = (0, 0, '');
my (%paint, $plain);
while ($vga =~ /\x0f0([0-9a-f])|(.)/gs) {
    if (defined $1) { $colour = $1; next; }
    my $ch = $2;
    $plain .= $ch;
    if ($ch eq "\n") { $column = 0; ++$row; next; }
    if ($ch ne ' ') {
        my $element = 'caption';
        if ($visible[$row] !~ /[A-Za-z]/) {
            $element = 'chip';
            if ($ch eq '#') {
                $element = $column < 21 ? '3' : $column < 28 ? '8' : $column < 35 ? '6' : 'Linux';
            }
        }
        $paint{$element}{$colour} = 1;
    }
    ++$column;
}
is($plain, $serial, 'VGA and serial display the same glyphs in the same cells');
is_deeply(\%paint, {3 => {a => 1}, 8 => {e => 1}, 6 => {c => 1},
                    Linux => {b => 1}, chip => {5 => 1}, caption => {b => 1}},
          'each digit, the Linux lettering, chip and caption use their VGA palette entries');
open my $cfg, '<', "$FindBin::Bin/../image/syslinux.cfg" or die $!;
my $config = do { local $/; <$cfg> };
like($config, qr/^DISPLAY boot\.msg\s*$/m, 'SYSLINUX selects the artwork');
like($config, qr/^LABEL serial\s*$/m, 'the named serial entry exists');
done_testing();
