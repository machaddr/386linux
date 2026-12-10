# 386Linux

386Linux runs a Linux 7.3.0 kernel and GNU userspace on AT-compatible 386
and 486 PCs. The same BIOS image boots from an IDE disk or a CompactFlash
card in True IDE mode. It includes a text console, Ethernet tools, editors
and native C, C++ and Python development tools. The kernel emulates x87
instructions when the machine has no floating-point coprocessor.

[Documentation](#documentation) · [Download and installation](#first-boot) · [Screenshots](assets/)

![Bash on a 486 guest with 16 MiB of RAM](assets/386linux-gnu-shell.png)

## First boot

Download the [source archive](https://github.com/machaddr/386linux/archive/refs/heads/main.zip)
and [build the disk image](#build-the-image).

Write `386linux-7.3.0.img` to an entire disk or a card of at least 2 GB.
Check the destination before writing. A raw image writer replaces its
partition table and files. The image contains a FAT16 boot partition,
an ext4 root partition and a 64 MiB swap file.

Select `linux` at the SYSLINUX menu for VGA. If the screen goes blank,
try `linux vga=normal`. For a serial terminal, choose `serial` and set
COM1 to 9600 baud, 8N1. Both entries open a local root shell. Run
`shutdown -h now` before switching off the machine.

The console was tested in 386 and 486 emulators with 16 MiB of RAM and
swap enabled. A small CMake build finished at 32 MiB. The broader
development tests on the 486 used 96 MiB. On a BOOK386, use
`memory-report` to compare the BIOS memory map with the RAM Linux can
allocate. [Memory guide](docs/memory.md) · [Swap guide](docs/swap.md)

## Build the image

Use x86-64 Linux with support for running 32-bit programs. WSL2 works
with the build directory on its Linux filesystem. Leave tens of GiB free
for the upstream source trees, cross compiler and package staging.

- **Compilers and build tools.** GNU Make, binutils, GCC and G++ with
  32-bit support, Bash, GNU Awk, Perl, Python 3, flex, bison, bc, gettext,
  gperf, texinfo, pkg-config, CMake, Meson, Ninja, Autoconf, Automake,
  Libtool and Vim.
- **Development headers.** GMP, MPFR, MPC, zlib, libelf, ncurses and OpenSSL.
- **Source and manuals.** Git, curl, GNU tar, gzip, xz, lzip, patch, rsync,
  file, xsltproc and DocBook XSL.
- **Disk image.** util-linux, kmod, fakeroot, dosfstools, mtools and e2fsprogs.
- **Optional boot testing.** QEMU for 486 guests and Bochs for an original 386.

```sh
make test
make image BUILD="$HOME/386linux-build" JOBS="$(nproc)"
cd dist
sha256sum -c 386linux-7.3.0.img.sha256
```

The build produces `dist/386linux-7.3.0.img` and exports a tab-separated
package manifest alongside it. The [Version 7.3.0 package manifest](docs/386linux-7.3.0.packages.txt)
lists the version and source SHA-256 for each entry. Lower `JOBS` if the
host runs out of memory. The disk defaults to 1152 MiB before rounding
to a BIOS cylinder boundary. Override it with `SIZE_MIB`.

## Documentation

- [Networking](docs/networking.md) covers DHCP, DNS, SSH and TLS.
- [Userland](docs/userland.md) covers Vim, native development, boot
  behavior and package maintenance.
- [Compression](docs/compression.md) has commands suited to small machines.
- [Kernel port](docs/kernel.md) explains the CPU and driver choices.
- [Kernel updates](docs/updater.md) covers upstream comparisons and pruning.
- [Cross toolchain](docs/toolchain.md) walks through the compiler and libc build.
- [Testing](docs/testing.md) covers disk checks, the emulator setup and
  how to reproduce a failure.

The original build scripts and tests are licensed under GPL-2.0-or-later.
Upstream and adapted code retain their own licenses. [GPL version 2](COPYING)
