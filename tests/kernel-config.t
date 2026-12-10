use v5.20;
use strict;
use warnings;
use FindBin qw($Bin);
use Test::More;

my $path = $ENV{KERNEL_CONFIG} // "$Bin/../kernel/configs/.config";
open my $fh, '<', $path or BAIL_OUT("Cannot open $path: $!");
my %config;
while (<$fh>) {
    chomp;
    $config{$1} = $2 if /^CONFIG_(\w+)=(.+)$/;
}
close $fh or die $!;

is($config{X86_MINIMUM_CPU_FAMILY}, 3, 'minimum CPU family is the 386');
for my $option (qw(M386 CC_OPTIMIZE_FOR_SIZE MATH_EMULATION EXT4_FS VFAT_FS
                   PATA_LEGACY ATA_PIIX SERIAL_8250_CONSOLE VGA_CONSOLE
                   MODULES DEVTMPFS INOTIFY_USER FHANDLE FILE_LOCKING NET UNIX
                   FUTEX COMPAT_32BIT_TIME SECCOMP SECCOMP_FILTER NET_SCHED SWAP
                   PREEMPT_NONE HZ_100 FIRMWARE_MEMMAP SLUB_TINY)) {
    is($config{$option}, 'y', "$option built in");
}
for my $option (qw(64BIT SMP X86_GENERIC X86_PAE X86_TSC X86_CX8
                   X86_REQUIRED_FEATURE_FPU X86_REQUIRED_FEATURE_CX8)) {
    isnt($config{$option} // 'n', 'y', "$option is optional or disabled");
}
for my $option (qw(BLK_DEV_FD EL3 NE2K_PCI SND_SB16 UNIX_DIAG PACKET_DIAG INET_DIAG
                   INET_TCP_DIAG INET_UDP_DIAG NETLINK_DIAG NET_SCH_SFQ NET_SCH_TBF
                   SCSI_AHA152X SCSI_AHA1542 SCSI_AHA1740 SCSI_AIC7XXX SCSI_ADVANSYS
                   SCSI_BUSLOGIC SCSI_FDOMAIN_PCI SCSI_FDOMAIN_ISA SCSI_GENERIC_NCR5380
                   SCSI_SYM53C8XX_2 SCSI_QLOGIC_FAS SCSI_AM53C974)) {
    is($config{$option}, 'm', "$option is available as a module");
}
done_testing();
