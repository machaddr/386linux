package BootMessage;
use v5.20;
use strict;
use warnings;
use Exporter qw(import);
our @EXPORT_OK = qw(encode_message);

sub encode_message {
    my ($source) = @_;
    $source =~ s/\r\n/\n/g;
    my ($vga, $serial) = ('', '');
    my %ink = (3 => 'a', 8 => 'e', 6 => 'c', '#' => 'b');
    my $pen = '';
    for my $line (split /(?<=\n)/, $source) {
        # In the chip drawing each digit is a stencil for its coloured pixels.
        # The legend and instructions are ordinary printable text.
        my $drawing = $line =~ /\A[ 386#|.'-]+\n?\z/;
        my $plain = $line;
        $plain =~ tr/386/###/ if $drawing;
        $serial .= $plain;
        for my $ch (split //, $line) {
            unless ($ch =~ /\s/) {
                my $next = $drawing ? ($ink{$ch} // '5') : 'b';
                $vga .= "\x0f0$next" if $next ne $pen;
                $pen = $next;
            }
            $vga .= $drawing && exists($ink{$ch}) ? '#' : $ch;
        }
    }
    # DISPLAY ignores CR. Return to the left margin after LF on a VT100.
    $serial =~ s/\n/\n\e[80D/g;
    return "\x13$vga\x0f07\x14$serial\x17";
}

1;
