#!/usr/bin/env perl
use v5.16;
use strict;
use warnings;
use Cwd qw(abs_path getcwd);
use Digest::SHA ();
use Fcntl qw(:flock);
use File::Find ();
use File::Path qw(make_path);
use File::Temp qw(tempdir tempfile);
use FindBin qw($RealBin);
use Getopt::Long qw(GetOptions);
use JSON::PP ();

my $project = abs_path("$RealBin/..");
my $policy = "$project/kernel/policy/era.paths";
my $driver_policy = "$project/kernel/policy/drivers-7.3.keep";
my %baseline = (i386 => '3.7.10', i486 => '7.0.14');
my $work = 'build/upstream';
my ($version, $latest, $prune_tree, $build_dir, $help);
GetOptions('version=s' => \$version, 'latest' => \$latest, 'work-dir=s' => \$work,
           'prune-tree=s' => \$prune_tree, 'build-dir=s' => \$build_dir, 'help' => \$help) or die usage();
if ($help) { print usage(); exit 0 }
die usage() if @ARGV || ($latest && defined $version);

if (defined $prune_tree) {
    die usage() if defined $version || $latest || defined $build_dir;
    my $tree = abs_path($prune_tree) // die "Missing source tree $prune_tree\n";
    prune($tree, \*STDOUT);
    exit 0;
}

$version = JSON::PP::decode_json(fetch_text('https://www.kernel.org/releases.json'))
    ->{latest_stable}{version} // die "Missing latest_stable.version\n" if $latest;
$version //= '7.3.0';
die "Expected a numeric kernel release, got '$version'\n"
    unless $version =~ /\A[1-9]\d*\.(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*))?\z/;
$version =~ s/^(\d+\.\d+)\.0$/$1/;
die "Candidate must differ from the two comparison releases\n"
    if grep { $_ eq $version } values %baseline;

make_path("$work/cache");
$work = abs_path($work);
open my $lock, '>>', "$work/.update.lock" or die "Open update lock: $!";
flock($lock, LOCK_EX) or die "Lock $work: $!";
my $destination = "$work/linux-$version";
my %pinned = sums(read_file("$project/kernel/policy/releases.sha256"));
if (-d $destination) {
    my $state = JSON::PP::decode_json(read_file("$destination/manifest.json"));
    my @archives = map { "linux-$_.tar.xz" } ($version, values %baseline);
    my @changed = grep { defined $pinned{$_} &&
        ($state->{archive_sha256}{$_} // '') ne $pinned{$_} } @archives;
    die "Prepared release inputs changed in $destination. Choose a fresh --work-dir.\n"
        if @changed;
    die "Incomplete or differently pruned snapshot in $destination. Choose a fresh --work-dir.\n"
        unless $state->{version} eq $version && $state->{policy_sha256} eq sha256($policy)
            && ($state->{driver_policy_sha256} // '') eq driver_digest($version)
            && -f "$destination/source/Makefile" && -f "$destination/reports/pruned.txt"
            && !grep { !-s "$destination/reports/$_-$baseline{$_}-to-$version.patch.gz"
                    || !-f "$destination/baselines/linux-$baseline{$_}/Makefile" } keys %baseline;
    print "Prepared release already present: $destination\n";
    build_candidate();
    exit 0;
}

my $stage = tempdir('.preparing-XXXXXXXX', DIR => $work, CLEANUP => 1);
my %digests;
for my $release ($baseline{i386}, $baseline{i486}, $version) {
    my ($major) = $release =~ /^(\d+)/;
    my $url = "https://cdn.kernel.org/pub/linux/kernel/v$major.x";
    my $name = "linux-$release.tar.xz";
    my $expected = $pinned{$name};
    if (!defined $expected) {
        my %remote = sums(fetch_text("$url/sha256sums.asc"));
        $expected = $remote{$name} // die "No upstream SHA-256 for $name\n";
    }
    my $archive = "$work/cache/$name";
    unless (-f $archive) {
        my ($fh, $incoming) = tempfile('.download-XXXXXXXX', DIR => "$work/cache", UNLINK => 1);
        close $fh or die "Close $incoming: $!";
        progress("Downloading $name");
        command('curl', curl_flags(), '-o', $incoming, "$url/$name");
        verify($incoming, $expected);
        rename $incoming, $archive or die "Publish $archive: $!";
    } else {
        verify($archive, $expected);
    }
    $digests{$name} = $expected;
    progress("Extracting $name");
    command('tar', '--no-same-owner', '-C', $stage, '-xJf', $archive);
}

my $original_dir = getcwd();
END { chdir $original_dir if defined $original_dir }
chdir $stage or die "Enter staging tree: $!";
make_path('reports', 'baselines');
for my $cpu (sort keys %baseline) {
    my $old = "linux-$baseline{$cpu}";
    my $new = "linux-$version";
    my $report = "reports/$cpu-$baseline{$cpu}-to-$version";
    my $symbol = $cpu eq 'i386' ? 'M386' : 'M486';
    die "Baseline $old lacks $symbol\n"
        unless read_file("$old/arch/x86/Kconfig.cpu") =~ /^config \Q$symbol\E$/m;
    progress("Comparing $old to $new ($cpu)");
    git_diff("$old/arch/x86/Kconfig.cpu", "$new/arch/x86/Kconfig.cpu", "$report.cpu.patch");
    git_diff($old, $new, "$report.patch");
    command('gzip', '-n', '-1', "$report.patch");
    rename $old, "baselines/$old" or die "Move $old: $!";
}
rename "linux-$version", 'source' or die "Move candidate: $!";
progress("Applying era policy to candidate");
open my $removed, '>', 'reports/pruned.txt' or die "Create pruning report: $!";
my $count = prune("$stage/source", $removed);
close $removed or die "Write pruning report: $!";
open my $manifest, '>', 'manifest.json' or die "Create manifest: $!";
print {$manifest} JSON::PP->new->canonical->pretty->encode({
    version => $version, comparisons => \%baseline, archive_sha256 => \%digests,
    policy_sha256 => sha256($policy), driver_policy_sha256 => driver_digest($version), removed_files => $count,
}) or die "Write manifest: $!";
close $manifest or die "Close manifest: $!";
chdir $original_dir or die "Return to $original_dir: $!";
rename $stage, $destination or die "Publish $destination: $!";
print "Prepared $destination/source ($count files removed). See $destination/reports\n";
build_candidate();

sub build_candidate {
    return unless defined $build_dir;
    command('bash', "$project/scripts/build-kernel.sh", "$destination/source", $build_dir);
}

sub usage {
    return <<'USAGE';
Usage: perl scripts/kernel-update.pl [--version 7.3.0 | --latest] [--work-dir DIR] [--build-dir DIR]
       perl scripts/kernel-update.pl --prune-tree DISPOSABLE_KERNEL_TREE > removed.txt
The default prepares upstream 7.3, known to Kbuild as 7.3.0. --latest follows
kernel.org's latest_stable. Each release has its own directory under the work
directory. --build-dir applies the CPU port and builds a candidate kernel and modules.
USAGE
}
sub progress { print STDERR "[kernel-update] $_[0]\n" }
sub curl_flags { return ('--fail', '--silent', '--show-error', '--location',
                         '--proto', '=https', '--proto-redir', '=https',
                         '--connect-timeout', '30', '--retry', '3') }
sub fetch_text {
    my ($url) = @_;
    open my $pipe, '-|', 'curl', curl_flags(), $url or die "Start curl: $!";
    local $/;
    my $body = <$pipe>;
    close $pipe or die "Fetch $url failed ($?)\n";
    return $body // '';
}
sub sums {
    my ($text) = @_;
    my %result;
    while ($text =~ /^([a-f0-9]{64})\s+\*?(linux-[\d.]+\.tar\.xz)\r?$/mg) {
        $result{$2} = $1;
    }
    return %result;
}
sub read_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Read $path: $!";
    local $/;
    return <$fh> // '';
}
sub sha256 {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Read $path: $!";
    return Digest::SHA->new(256)->addfile($fh)->hexdigest;
}
sub verify {
    my ($path, $expected) = @_;
    die "SHA-256 mismatch in $path (expected $expected)\n" unless sha256($path) eq $expected;
}
sub command {
    system(@_) == 0 or die "Command failed ($?): @_\n";
}
sub git_diff {
    my ($old, $new, $output) = @_;
    my $status = system('git', '-c', 'core.autocrlf=false', 'diff', '--no-index',
        '--no-renames', '--no-ext-diff', '--no-textconv', '--binary', '--no-color',
        "--output=$output", '--', $old, $new);
    # git diff --no-index uses exit 1 for a successful comparison with differences.
    die "Comparison failed for $old, $new ($status)\n" unless $status == 0 || $status == 256;
}
sub driver_digest {
    return $_[0] eq '7.3' ? sha256($driver_policy) : '';
}

sub prune {
    my ($tree, $report) = @_;
    die "Expected an extracted kernel tree in $tree\n"
        unless -f "$tree/Makefile" && -f "$tree/Kconfig" && -f "$tree/arch/x86/Kconfig.cpu";
    my @roots;
    for my $line (split /\n/, read_file($policy)) {
        $line =~ s/\r$//;
        next if $line =~ /^(?:#|\s*$)/;
        if ($line eq 'arch/!x86/') {
            opendir my $dh, "$tree/arch" or die "Open arch: $!";
            push @roots, map { "arch/$_" } grep {
                /^[\w-]+$/ && $_ ne 'x86' && -d "$tree/arch/$_" && !-l "$tree/arch/$_"
            } readdir $dh;
        } else {
            die "Invalid pruning rule '$line'\n" unless $line =~ m{\A(?:[\w-]+/)+\z};
            chop $line;
            push @roots, $line;
        }
    }
    my @files;
    for my $root (@roots) {
        my $dir = "$tree/$root";
        next unless -d $dir;
        die "Symlink in pruning path $dir\n" unless (abs_path($dir) // '') eq $dir;
        File::Find::find({ no_chdir => 1, wanted => sub {
            my $name = $File::Find::name;
            return unless $name =~ /\.(?:c|S|s|rs|dts|dtsi)$/ && (-l $name || -f _);
            push @files, substr($name, length($tree) + 1);
        } }, $dir);
    }
    my $makefile = read_file("$tree/Makefile");
    if ($makefile =~ /^VERSION\s*=\s*7\s*$/m &&
        $makefile =~ /^PATCHLEVEL\s*=\s*3\s*$/m && $makefile =~ /^SUBLEVEL\s*=\s*0\s*$/m) {
        my %keep = map { s/\r$//; $_ => 1 }
                   grep { m{^(drivers|sound)/} } split /\n/, read_file($driver_policy);
        die "Invalid driver input list\n" unless $keep{'drivers/ata/pata_legacy.c'} && $keep{'drivers/block/loop.c'};
        for my $type (qw(drivers sound)) {
            File::Find::find({no_chdir => 1, wanted => sub {
                return unless /\.(?:c|S|s|rs)$/ && (-f $_ || -l $_);
                my $rel = substr($_, length($tree) + 1);
                push @files, $rel unless $keep{$rel};
            }}, "$tree/$type");
        }
    }
    my %unique = map { $_ => 1 } @files;
    for my $name (sort keys %unique) {
        unlink "$tree/$name" or die "Remove $name: $!";
        print {$report} "$name\n" or die "Write pruning report: $!";
    }
    return scalar keys %unique;
}
