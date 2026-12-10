# Why a 16 MiB BOOK386 reports about 10 MiB

Start with `memory-report` as root. The command shows the firmware RAM
ranges, kernel boot reservations, current memory counters, CPU/FPU
information and the boot command line. To keep a copy for a bug report,
run `memory-report > /root/memory-report.txt`.

Read the firmware map first. If it reaches roughly 16 MiB, Linux has
detected the installed RAM. If the map itself stops near 10 MiB, check the
BIOS, chipset and memory installation. The kernel keeps a copy of the
firmware map in `/sys/firmware/memmap` even after the boot messages have
left the log buffer.

## Read the numbers in order

A physical BOOK386 boot log from December 2, 2026 showed these lines.

```text
Memory: 9212K/15992K available (3257K kernel code, 618K rwdata,
792K rodata, 304K init, 216K bss, 6076K reserved, 0K cma-reserved)
Freeing unused kernel image (initmem) memory: 304K
```

The 15,992 KiB figure comes from the firmware map and is consistent with
16 MiB installed after the conventional PC memory hole between 640 KiB
and 1 MiB. The kernel reserves RAM for its image and early allocations,
including page metadata and page tables. The reserved total already
includes the kernel image. Linux returns the initialization pages to the
allocator after boot.

`MemTotal`, shown by `free`, `top`, and Neofetch, counts RAM managed by
the allocator after permanent reservations. `MemAvailable` estimates
how much of that memory can be allocated without swapping. With this
firmware map, adding `mem=16M` cannot reclaim the kernel pages. Only use
`memmap=` with a verified physical map because it can mark ROM or device
addresses as writable RAM.

QEMU 486 guests with the same RAM reported identical memory totals and
reservations with and without a coprocessor. Software x87 emulation uses
some kernel code and per-task state. It mainly costs time when floating
point executes through a trap.

## Compare kernel builds

On identical 16 MiB QEMU hardware, the rebuilt image dropped boot
reservations from 6,076 KiB to 5,712 KiB and raised `MemTotal` from
10,092 KiB to 10,440 KiB. A separate slab snapshot measured 2,168 KiB
with the small allocator profile versus 3,820 KiB in an intermediate
build using the full allocator. After freeing 288 KiB of initialization
memory, the rebuilt guest had 5,424 KiB of permanent boot reservations.
Slab, stacks, page tables, caches and applications then allocate from
the managed RAM. A new measurement on the physical BOOK386 is still needed.

The kernel uses `-Os`, the small slab profile, a 100 Hz tick and no
forced preemption. Optional SCSI adapters are modules, which keeps
their code out of RAM on IDE-only machines. When measuring a new build,
use the same CPU, RAM, boot flags and workload, then compare the boot log
and the memory counters. The size of the compressed kernel on disk
measures storage, while the counters measure resident memory.

The default 64 MiB swap file helps applications at 16 MiB. The kernel
itself stays in RAM. The combined administration, CPU and Python checks
passed at 16 MiB in the QEMU 486 and Bochs 386 configurations after the
small allocator was enabled. The full native development suite used
96 MiB.
