# The 386Linux command line

The image boots to a local root Bash shell. `/bin/sh` is Dash, so use
`#!/bin/bash` for scripts that need Bash syntax. The console uses
`C.UTF-8` for filenames and terminal text. GNU libc supplies `iconv`.
Use `gnu-iconv` if you need the standalone GNU libiconv encodings.

Programs live in `/usr/bin`, administration tools in `/usr/sbin` and
libraries in `/usr/lib`. Compatibility symlinks keep `/bin`, `/sbin`
and `/lib` paths working. Run `ldconfig` after changing guest shared
libraries. The disk image already has a loader cache.

Run `neofetch --stdout` for a summary or `memory-report` for the
firmware map, kernel reservations and swap. The package count in
Neofetch comes from the installed manifest.

## Edit, build and test at the console

Use nano for a straightforward editor or Vim for project work.
Vim ships with the Phosphor 386 console theme, a light C/C++ syntax file
and four-space indentation. Put personal settings in `~/.vimrc`.

- **F4 or :Files** toggles the file sidebar. Use `:Explore` to browse
  in the current window.
- **F5 or :CBuild** builds a CMake, Meson, Ninja or Make project and
  collects diagnostics in quickfix. Use `:copen`, `:cnext` and
  `:cprevious` to visit the messages.
- **:CTest** runs the selected build's tests.
- **F6 or :CCheck** asks ALE for GCC or G++ diagnostics.
- **F8 or :COutline** toggles the symbol outline. Use `:CTags` to
  refresh tags, `Ctrl-]` to jump and `Ctrl-T` to go back.
- **:CFormat** runs Uncrustify with the project's `uncrustify.cfg`
  or the copy in `/etc/`.
- **:Git** opens Fugitive. **:CDebug ./program** starts Termdebug with
  GDB. **:terminal** opens a shell. Press Ctrl-W N to return to
  terminal-normal mode.

ALE, Tagbar and Fugitive load on first use. For their other upstream
commands or mappings, load a package with `:packadd`. Netrw,
mucomplete, Commentary and Surround are ready at startup. Run
`vimtutor` for an interactive introduction.

The native compilers default to the original 80386. Try a short build
before configuring a large project.

```sh
cat > /tmp/hello.c <<'EOF'
#include <stdio.h>
int main(void) { return puts("Hello from 386Linux") < 0; }
EOF
cc -std=c11 /tmp/hello.c -o /tmp/hello
/tmp/hello
```

Use `g++` or `c++` to link a C++ program, and compile with `-g`
when debugging with GDB. `pkg-config --cflags --libs check` gives the
flags for the Check framework. GoogleTest, Catch2 and doctest ship
CMake package files. The image also includes ccache, GNU Global,
Ctags, Cppcheck, Git, Meson, Flex, Bison, libuv and fmt. To cache
repeat builds, use `ccache gcc` or `ccache g++`. The cache defaults
to 32 MiB on disk.

For a CMake project, the console defaults to Ninja, `MinSizeRel` and
one worker for builds and tests.

```sh
cmake -S . -B build
cmake --build build
ctest --test-dir build --output-on-failure
```

On a small machine, run Make or Ninja with `-j1`, keep swap active,
and allow enough time for compiler probes. A small CMake build
completed on the emulator with 32 MiB. The broader C++ testing suite
used 96 MiB.

## Python

CPython 3.11.18 includes its standard library, C headers, and
`ensurepip`. Start `python3` for a prompt or create a virtual
environment and use its interpreter.

```sh
python3 -m venv env
env/bin/python -c 'import sqlite3; print(sqlite3.sqlite_version)'
```

The image includes SQLite, GNU dbm, ctypes, Readline, curses, decimal
arithmetic and gzip, bzip2 and XZ support. Use `dbm.gnu` for a local
key/value database and the `zstd` command for Zstandard files. The
image omits Tk, the old `dbm.ndbm` backend and the internal tests.
Python's `ssl` and `hashlib` link against the private OpenSSL under
`/usr/lib/python-openssl`. Trust uses `/etc/ssl/cert.pem`.
Native extensions use the guest GCC.

## Boot and drivers

SysVinit starts a script that mounts the boot filesystem, enables the
64 MiB swap file and starts device discovery. When the kernel reports
16 MiB or less, udev runs one worker and syslogd stays off by default.
To enable local logs with a 256 KiB rotation and one backup, use this
command.

```sh
syslogd -s -s -l -m 0 -r 256k:1
logger -t test 'hello'
tail /var/log/messages
```

Use `linux vga=normal` if the default VGA timing gives trouble.
For overscan, `stty cols 76` narrows the current console and
`stty cols 80` restores it. The `serial` boot entry uses COM1 at
9600 baud, 8N1. Restrict physical and serial access since both login
consoles open a root shell. Use `shutdown -h now` before power off
or `shutdown -r now` to restart.

udev loads drivers for devices with a sysfs modalias. For a
jumper-configured ISA card, check the actual jumper settings and use
`modinfo -p MODULE` to find the accepted parameters. For example, a
Sound Blaster 16 set to 0x220, IRQ 5, DMA 1 and high DMA 5 can use
these lines.

```text
# /etc/modules
snd-sb16

# /etc/modprobe.d/sound-blaster.conf
options snd-sb16 isapnp=0 port=0x220 irq=5 dma8=1 dma16=5
```

Run `modprobe snd-sb16` to load it now. Use `lsmod` and
`cat /proc/interrupts` to check it. Login can start before unrelated
udev events finish, so check that a device is ready before using it.

## Build a root filesystem

Run `make rootfs` for the release or invoke the userland script with
an existing SDK and a new output directory. Use a Linux filesystem
and a host that can run 32-bit binaries for the smoke tests.

```sh
TOOLCHAIN=/path/to/i386-sdk \
USERLAND_CACHE=/path/to/downloads \
USERLAND_WORK=/path/to/package-builds \
bash scripts/build-userland.sh /path/to/rootfs
```

The script verifies archives, builds each package for i386, and stages
its installation before merging the filesystem. It refuses to merge
different files at the same path. It publishes the root only after
the checks pass. Rerunning after a failure reuses verified downloads
and completed package builds. Look under
`<USERLAND_WORK>/<sdk-id>/logs/` for the compiler output. If
`USERLAND_WORK` is unset, the work directory is `.386linux-userland`
beside the output.

`JOBS` defaults to the host CPU count. The largest C++ recipes use
`HEAVY_JOBS`, which defaults to the smaller of `JOBS` and one
worker per 768 MiB of RAM, with at least one worker. For a subset
build, set `USERLAND_PACKAGES` to a package list. The resolver adds
the dependencies and uses the checked-in build order. Use the full
selection for a release disk.

## Update a package

1. Edit the version and URL in `userland/sources.lock` and verify
   the digest in `userland/sources.sha256`. Bash and Readline take
   separately pinned patches in numeric order. Use
   `make check-gnu-releases` to compare GNU release pins.
2. Keep the selection in `userland/packages.list` alphabetical.
   Put new dependencies ahead of their consumers in
   `userland/build-order.list`. Review the recipe and local
   patches before rebuilding. Netrw shares Vim's source archive,
   and libatomic shares GCC's, so change the paired pins together.
3. Build the new root and boot an image. An x86 ELF header confirms
   the file format. An original-386 emulator check can catch
   later instructions in the compiler output or loaded libraries.

The guest records names, versions and source digests in
`/usr/share/386linux/packages.tsv`. The build exports the same data
alongside the disk image. See the [Version 7.3.0 package manifest](386linux-7.3.0.packages.txt)
for the package versions and digests in that image. Package notices are
installed under `/usr/share/doc`. Keep matching sources and patches
available for a distributed image. To populate and verify a mirror,
run these commands from the checkout.

```sh
perl userland/archive.pl fetch /path/to/source-mirror
perl userland/archive.pl verify /path/to/source-mirror
perl tests/userland.t /path/to/rootfs
```
