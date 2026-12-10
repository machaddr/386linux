# Test a 386Linux image

Run `make test` for the Perl checks. Use `make boot-test` to build the
disk if needed and boot it in QEMU. To check a disk you already have,
give `prove` its path directly.

```sh
IMAGE=dist/386linux-7.3.0.img BOOT_TEST=1 GUEST_RAM=16M \
    prove -v tests/image.t tests/qemu-boot.t tests/qemu-vga.t
```

The image test checks the MBR, partition bounds, FAT16 cluster count,
boot files and the ext4 journal. With `debugfs` installed, it also
checks the swap file's permissions, allocation and header. QEMU boots
a 486 with and without an FPU, uses snapshot writes and saves serial
logs in `build/boot-logs/`. The VGA test drives the guest keyboard and
checks the screen geometry, `ls`, nano, Vim colors and a file copy in
Midnight Commander. Set `VGA_NANO_PPM` to an absolute path to save the
nano screen.

For an updated gallery, run `python3 scripts/capture-screenshots.py`
with PNG-capable QEMU. Use `--image` to capture a particular disk image.
The script saves screenshots in [`assets/`](../assets/).

## Test an original 386 or an early 486

QEMU's 486 model has CPUID. Use Bochs 3.0 for the original 386 and early
486 paths. The original-386 fixture corrects how Bochs decodes ESC
operands, delivers the device-not-available exception when CR0.EM is
set, and executes FWAIT with no FPU. Apply it before configuring Bochs.
Run these commands from the 386Linux source directory on Linux.

```sh
project=$PWD
git clone --depth 1 --branch REL_3_0_FINAL https://github.com/bochs-emu/Bochs ~/bochs-386linux
cd ~/bochs-386linux
git apply --directory=bochs "$project/tests/fixtures/bochs-3.0-no-fpu.patch"
mkdir -p build-386
cd build-386
../bochs/configure --enable-cpu-level=3 --disable-fpu --disable-x86-64 \
    --disable-pci --disable-debugger --disable-x86-debugger --with-nogui \
    --without-x11 --disable-docbook --disable-plugins
make -j3
cd "$project"
make bochs-test BOCHS_386="$HOME/bochs-386linux/build-386/bochs" \
    BOCHS_BIOS_DIR="$HOME/bochs-386linux/bochs/bios"
```

For an early 486, also apply `tests/fixtures/bochs-3.0-pre-cpuid-486.patch`
with `git apply --directory=bochs` from the Bochs checkout. This makes
EFLAGS.AC writable and leaves EFLAGS.ID fixed so CPUID faults. Configure
a second build directory named `build-486` using the same options with
`--enable-cpu-level=4`. After building it, run this from the project root.

```sh
BOCHS_CPU_FAMILY=4 BOCHS_486="$HOME/bochs-386linux/build-486/bochs" \
    BOCHS_BIOS_DIR="$HOME/bochs-386linux/bochs/bios" prove -v tests/bochs-boot.t
```

Bochs defaults to 16 MiB, an ISA IDE disk and COM1. Its console test
checks CPU reporting, software floating point, mounts, device discovery
and module loading. Set `BOCHS_RAM_MIB` to change RAM, or `GUEST_RAM`
for QEMU, which defaults to 32M. Raise `BOOT_TIMEOUT` for slow runs.
Check one guest suite at a time on hosts with limited RAM.

## Choose a workload

Set the relevant variable to 1 when running the serial test, then read
the matching log under `BOOT_LOG_DIR` (defaults to `build/boot-logs/`).

- `BOOT_ADMIN` and `BOOT_CLI_TOOLS` exercise filesystem and process
  tools, SQLite, jq, compression, tmux and other console utilities.
- `BOOT_VIM_DEVELOPMENT` covers the built-in terminal, syntax, tags,
  compilation diagnostics and formatting. Run it at 16 MiB with swap.
- `BOOT_NATIVE_GCC` and `BOOT_NATIVE_CXX` compile and execute examples
  with the guest compiler. `BOOT_CCACHE` checks native C/C++ cache hits
  and shared and static atomic runtimes. Allow 96 MiB for that workload.
- `BOOT_CMAKE` builds and tests a small C project with CMake and Ninja.
  The successful release trials used 32 MiB with swap. At 16 MiB the
  compiler identification or ABI probe did not finish during the trial.
- `BOOT_DEVELOPMENT` and `BOOT_MODERN_DEVELOPMENT` exercise the broader
  native tools, frameworks, Meson and Python environments. Use 96 MiB.
- `BOOT_PYTHON` checks imports, SQLite, ctypes and compression. Add
  `BOOT_NATIVE_GCC` to build and import a C extension.
- `BOOT_DHCP` attaches a private Ethernet network in QEMU and checks
  the lease, route and restricted dhcpcd worker. `BOOT_NETWORK_CLIENTS`
  checks SSH/SFTP, Nmap, Lynx HTTPS and Irssi TLS against local servers.
  `BOOT_TLS` checks curl and Wget with a local HTTPS server and extends
  the Python TLS checks when `BOOT_PYTHON` is set.
- `BOOT_NO_SWAP` checks a boot with `386linux.noswap`. On the normal
  boot, expect 65,532 KiB of usable swap.

For example, test native development against the existing image.

```sh
IMAGE=dist/386linux-7.3.0.img BOOT_TEST=1 BOOT_DEVELOPMENT=1 \
    GUEST_RAM=96M BOOT_TIMEOUT=600 prove -v tests/qemu-boot.t
```

Use `BOOT_LEGACY_CPU=1` for the CPU regression in QEMU or Bochs. It
checks kernel writes to forked or read-only mappings, a clear across
a page boundary, the 386 compare/exchange service, x87 inheritance and
reset, ptrace and the state restored after signals. To avoid compiling
the fixture in a 16 MiB guest, build and strip
`tests/fixtures/legacy-cpu.c` with the SDK and set
`BOOT_LEGACY_CPU_BINARY` to the absolute path of the executable. The
test passes it over COM1.

## Measure a startup change

The installed `startup-bench` times fork, exec and exit for a fixed set
of short commands. Run `startup-bench warm 15` or
`startup-bench cold 7` as root. The warm run measures after an untimed
launch. The cold run drops reclaimable page, inode and dentry caches
before each sample. Host disk caches and active shared pages may still
be in memory. The timers exclude the cache operations.

Use the same harness executable, CPU model, RAM, swap and host storage
for both disks. Run the tests sequentially. The harness fixes its locale
to C. QEMU uses one TCG thread with a 32 MiB translation cache.

```sh
SDK=/path/to/sdk
source scripts/target-flags.sh
"$SDK/bin/i386-linux-gnu-gcc" $TARGET_CFLAGS tests/fixtures/startup.c $TARGET_LDFLAGS -o /tmp/startup-bench
"$SDK/bin/i386-linux-gnu-strip" --strip-unneeded /tmp/startup-bench
IMAGE=/path/to/image.img BOOT_TEST=1 GUEST_RAM=16M BOOT_STARTUP=1 \
    BOOT_STARTUP_BINARY=/tmp/startup-bench BOOT_TIMEOUT=1200 \
    BOOT_LOG_DIR=/path/to/candidate-logs prove -v tests/qemu-boot.t
```

`BOOT_STARTUP_WARM_SAMPLES` and `BOOT_STARTUP_COLD_SAMPLES` accept 1
through 101. The serial log's `STARTUP,` rows include sample count,
median, 90th percentile, minimum and maximum in microseconds. Save the
baseline and candidate logs in different directories.

```sh
perl scripts/compare-startup.pl --before /path/to/baseline-logs \
    --after /path/to/candidate-logs --output /tmp/startup.csv
```

The comparison checks that the sample sets match. Negative changes mean
launch through exit took less time. Use measurements on physical hardware
for conclusions about that machine.

## Send a reproducible report

Include the image checksum, CPU and FPU, installed RAM, disk adapter,
BIOS and boot entry. For a program failure, give the command, output and
whether swap was active. For a boot failure, capture COM1 if possible.
If the shell starts, also save `memory-report`.
