package MergedUsr;
use strict;
use warnings;
use Exporter qw(import);
use File::Basename qw(dirname);
use File::Compare qw(compare);
use File::Spec::Unix;
use File::Temp qw(tempfile);
our @EXPORT_OK = qw(merge_usr);

# All paths passed between these routines are absolute *guest* paths. A
# symlink such as /lib/ld-linux.so.2 must never resolve through the build host.
sub normalize {
    my @path;
    for (split m{/+}, $_[0]) {
        next if $_ eq '' || $_ eq '.';
        if ($_ eq '..') { pop @path if @path; next }
        push @path, $_;
    }
    return '/' . join('/', @path);
}

sub link_destination {
    my ($root, $path) = @_;
    my $target = readlink("$root$path") // die "readlink $path: $!";
    return normalize($target =~ m{^/} ? $target : dirname($path) . "/$target");
}

sub merged_path {
    my ($path) = @_;
    $path =~ s{^/(bin|sbin|lib)(?=/|$)}{/usr/$1};
    return $path;
}

# Only needed when a package installed a file and another installed a SONAME
# link to an equivalent file. Resolve each component inside the staging tree.
sub resolve_guest {
    my ($root, $path) = @_;
    my @parts = split '/', $path;
    my @prefix;
    my $links = 0;
    while (@parts) {
        my $part = shift @parts;
        next if $part eq '' || $part eq '.';
        if ($part eq '..') { pop @prefix if @prefix; next }
        my $entry = "$root/" . join('/', @prefix, $part);
        if (-l $entry) {
            die "Too many symbolic links in $path\n" if ++$links > 40;
            my $value = readlink($entry) // die "readlink $entry: $!";
            @prefix = () if $value =~ m{^/};
            unshift @parts, split '/', $value;
        } else {
            push @prefix, $part;
        }
    }
    return "$root/" . join('/', @prefix);
}

# Earlier rootfs builds installed a stripped runtime in /lib and a second
# copy with debug sections alongside the native compiler's development files.
sub same_legacy_libgcc {
    my ($stripped, $debug) = @_;
    return unless -f $stripped && !-l $stripped && -f $debug && !-l $debug;
    return unless ((stat $stripped)[2] & 07777) == 0755 && ((stat $debug)[2] & 07777) == 0644;
    my ($fh, $scratch) = tempfile(UNLINK => 1);
    close $fh or die "close $scratch: $!";
    system('strip', '--strip-unneeded', '-o', $scratch, $debug) == 0 or return;
    return compare($stripped, $scratch) == 0;
}

sub merge_entry {
    my ($root, $old, $new) = @_;
    my ($src, $dst) = ("$root$old", "$root$new");
    my $exists = -l $dst || -e $dst;
    my $source_link = -l $src ? merged_path(link_destination($root, $old)) : undef;
    my $target_link = -l $dst ? merged_path(link_destination($root, $new)) : undef;

    if (defined $source_link && $source_link eq $new) {
        die "Missing target for $old -> $new\n" unless $exists && ($target_link // '') ne $new;
        unlink $src or die "unlink $old: $!";
        return;
    }
    if (defined $target_link && $target_link eq $new) {
        # A package already supplied a compatibility link in the reverse direction.
        unlink $dst or die "unlink $new: $!";
        $exists = 0;
    }
    if (!defined $source_link && -d $src) {
        die "Directory conflict: $old and $new\n" if $exists && (-l $dst || !-d $dst);
        mkdir $dst, 0755 or die "mkdir $new: $!" unless $exists;
        opendir my $dh, $src or die "opendir $old: $!";
        my @children = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh or die "closedir $old: $!";
        merge_entry($root, "$old/$_", "$new/$_") for @children;
        chmod((stat($src))[2] & 07777, $dst) or die "chmod $new: $!" unless $exists;
        rmdir $src or die "rmdir $old: $!";
        return;
    }
    if ($exists) {
        if ($old eq '/lib/libgcc_s.so.1' && same_legacy_libgcc($src, $dst)) {
            rename $src, $dst or die "rename $old to $new: $!";
            return;
        }
        if (defined $source_link && defined $target_link) {
            die "Conflicting links: $old -> $source_link, $new -> $target_link\n"
                unless $source_link eq $target_link;
        } else {
            my ($a, $b) = map { resolve_guest($root, $_) } ($old, $new);
            die "Conflicting files: $old and $new\n" unless -f $a && -f $b
                && (((stat $a)[2] ^ (stat $b)[2]) & 07777) == 0 && compare($a, $b) == 0;
        }
        unlink $src or die "unlink $old: $!";
    } elsif (defined $source_link) {
        my $value = readlink($src) // die "readlink $old: $!";
        # Relative references must follow the relocated link's new parent.
        $value = File::Spec::Unix->abs2rel($source_link, dirname($new)) unless $value =~ m{^/};
        symlink $value, $dst or die "symlink $new: $!";
        unlink $src or die "unlink $old: $!";
    } else {
        rename $src, $dst or die "rename $old to $new: $!";
    }
}

sub merge_usr {
    my ($root) = @_;
    die "Expected a real /usr directory in $root\n" unless -d "$root/usr" && !-l "$root/usr";
    for my $dir (qw(bin sbin lib)) {
        my $target = "usr/$dir";
        my $dst = "$root/$target";
        die "Expected a real /$target directory\n" if -l $dst || (-e $dst && !-d $dst);
        mkdir $dst, 0755 or die "mkdir /$target: $!" unless -d $dst;
        if (-l "$root/$dir") {
            next if readlink("$root/$dir") eq $target;
            die "Unexpected link /$dir\n" unless link_destination($root, "/$dir") eq "/$target";
            unlink "$root/$dir" or die "unlink /$dir: $!";
        } elsif (-e "$root/$dir") {
            merge_entry($root, "/$dir", "/$target");
        }
        symlink $target, "$root/$dir" or die "symlink /$dir: $!";
    }
}

1;
