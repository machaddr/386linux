# The 386Linux kernel

The release builds one 32-bit, single-processor kernel for 386 and 486
systems. The upstream archive is `linux-7.3.tar.xz`. Its Makefile reports
7.3.0 and the image boots it as `7.3.0-386linux`.

## What it took to boot an original 386

The kernel builds with `CONFIG_M386=y`, `-march=i386 -mtune=i386`
and `-Os`. The size flags also reach the boot decompressor, vDSO and LZ4
routines. The port disables `CONFIG_X86_GENERIC` so it can retain legacy
scheduling and 16-byte cache-line alignment. Several changes belong in
the kernel because compiler flags alone cannot select these code paths.

- Early boot checks EFLAGS.AC, preserves the 386's CR0 semantics and
  enforces CPU family 3 as the minimum.
- Uniprocessor atomics mask local interrupts for compare/exchange and
  exchange/add. The upstream 64-bit fallback covers CPUs without
  CMPXCHG8B. The port also exposes a 32-bit compare/exchange operation
  for glibc. It enables both 32-bit-time and time64 futex interfaces.
- TLB invalidation reloads CR3 on the 386 and can flush individual
  pages on the 486. WBINVD is guarded.
- The 386 needs software help when the kernel writes to user pages.
  It checks page permissions and resolves faults through the current
  VM and stack-expansion APIs, including writes to copy-on-write
  mappings. Native bulk copies and clears are selected only after the
  processor passes the supervisor write-protection test.

The kernel probes for a coprocessor and falls back to software x87
emulation. Use `no387` to force the emulation path. Forked processes
and POSIX threads inherit the parent's x87 register state and rounding
mode. The restore path uses absolute regset offsets after the ABI
environment header and handles the split at the rotating stack's TOP
index. The signal and ptrace tests cover this case. Deferred emulated
faults use the current FPU decoder. A divide by zero sends `FPE_FLTDIV`
and the faulting instruction address to an `SA_SIGINFO` handler.

Upstream history for the port includes 486 configuration removal
(`8b793a92d862`), unconditional CX8 (`2bebd986eddb`), math-emulation
glue removal (`ab05214025ee`) and x87 emulator removal
(`823caa173884`).

## Read /proc/cpuinfo on a pre-CPUID system

Without CPUID, the kernel checks EFLAGS.AC to distinguish 80386-class
from 80486-class processors. A supported Cyrix identification register
may supply a vendor, model or stepping. CPUID leaf 1 can also supply
numeric model and stepping values, including zero. Otherwise the fields
read `unknown`. The CPU reset signature in EDX is already gone by the
time BIOS hands control to Linux.

Virtual addresses are 32-bit. Physical address width and cache geometry
depend on the chip and stay `unknown` when the hardware gives no report.
A CLFLUSH size of zero indicates the instruction is unavailable.
`wp` reports the supervisor write-protection test. The 386 uses the
software path when the test returns `no`.

## Choose drivers and build

The release configuration is `kernel/configs/.config` in the project.
The boot disk drivers (ISA PATA and early PCI IDE), FAT, ext4, VGA,
AT keyboard and 8250 serial support are built in. Drivers for SCSI,
floppy, CD-ROM, ISA sound, networking, PC Cards and parallel ports can
load as modules. For a SCSI root disk, build the adapter and transport
into the kernel. The image boots without an initramfs.

The release uses a 100 Hz tick, no forced preemption and
`CONFIG_SLUB_TINY=y` to save memory on single-CPU systems. It keeps the
firmware memory map available for the BOOK386 diagnostics.

Use `make kernel` for the release or build separately with the project's
SDK and a clean source tree on a Linux filesystem.

```sh
CROSS_COMPILE="$HOME/386linux-build/sdk/bin/i386-linux-gnu-" JOBS=4 \
    bash scripts/build-kernel.sh /path/to/linux-7.3/source "$HOME/386linux-build/kernel"
```

The script applies the local patches to a copy, runs `olddefconfig`
and builds `bzImage` and the modules. It strips the modules and runs
`depmod`. The output contains `config` and
`modules/lib/modules/7.3.0-386linux/`. The `current` symlink selects a
complete generation under `releases/` so you can switch back if needed.

For a config change, apply the patches in a disposable tree and copy
`kernel/configs/.config` to the object directory. Run
`make ARCH=i386 O=/absolute/path/to/objects menuconfig`, review the diff,
and copy the resulting `.config` back. Build the image with the kernel
and modules from the same generation. For an upstream rebase, compare
the resolved settings with the kernel's `scripts/diffconfig` tool.

The [emulator test guide](testing.md) covers an original-386 Bochs build
and checks for x87 faults, register restore and memory permissions.
