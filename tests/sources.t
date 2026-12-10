use v5.20;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use File::Copy qw(copy);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

my $dir = tempdir(CLEANUP => 1);
copy("$FindBin::Bin/../userland/archive.pl", "$dir/archive.pl") or die $!;
sub write_file {
    my ($name, $value) = @_;
    open my $out, '>:raw', "$dir/$name" or die $!;
    print {$out} $value or die $!;
    close $out or die $!;
}
my $content = "example release\n";
write_file('sources.lock', "example\t2.31\thttps://example.org/gnu/example-{version}.tar.gz\n");
write_file('sources.sha256', sha256_hex($content) . "  example-2.31.tar.gz\n");
write_file('example-2.31.tar.gz', $content);
open my $manifest, '-|', $^X, "$dir/archive.pl", 'manifest' or die $!;
is(<$manifest>, join("\t", 'example', '2.31', sha256_hex($content),
    "https://example.org/gnu/example-2.31.tar.gz\n"), 'expands editable version and joins detached digest');
ok(close($manifest), 'catalog validated');
open $manifest, '-|', $^X, "$dir/archive.pl", 'manifest', 'example' or die $!;
like(<$manifest>, qr/^example\t2\.31\t/, 'manifest can select an individual package');
ok(close($manifest), 'filtered manifest validated');
is(system($^X, "$dir/archive.pl", 'verify', $dir, 'example'), 0, 'cached source matches pin');
write_file('example-2.31.tar.gz', "damaged\n");
isnt(system($^X, "$dir/archive.pl", 'verify', $dir, 'example'), 0, 'damaged source rejected');
isnt(system($^X, "$dir/archive.pl", 'verify', $dir, 'typo'), 0, 'unknown selected package rejected');

write_file('example-2.31.tar.gz', $content);
my $entry = "example\t2.31\thttps://example.org/gnu/example-{version}.tar.gz\n";
write_file('sources.lock', $entry . "bundled\t2.31\thttps://example.org/gnu/example-{version}.tar.gz\n");
is(system($^X, "$dir/archive.pl", 'verify', $dir), 0,
   'bundled components can share the exact same verified source archive');
write_file('sources.lock', $entry . "other\t2.31\thttps://other.example/gnu/example-{version}.tar.gz\n");
isnt(system($^X, "$dir/archive.pl", 'verify', $dir), 0,
     'different source URLs cannot collide on a cache filename');
done_testing();
