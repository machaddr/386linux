# Build the i386 SDK

Run `make sdk` on the Linux build host. By default the SDK lands under
`$HOME/.cache/386linux/sdk`. Its tools run on the host and produce
`i386-linux-gnu` executables and libraries for 386Linux.

Use a Linux filesystem for the SDK and its work files. GCC needs a
native C++ compiler and the GMP, MPFR and MPC development headers.
Building glibc also needs GNU Make, GNU Awk, Bison and Python 3. Source
versions and digests come from `userland/sources.lock` and
`userland/sources.sha256`.

## How the bootstrap works

1. Sanitize the patched i386 UAPI headers, including the guarded
   byte-swap code and the 386 atomic operation number. Build binutils
   and the GCC C and C++ front ends with i386 as the default target.
2. Install glibc's headers and its temporary `gnu/stubs.h`, then build
   GCC's hosted limits header against those headers.
3. Build the static GCC runtime and startup objects. Install them in
   the cross compiler's versioned directory.
4. Build glibc, the atomic helpers and the ELF interpreter,
   `/lib/ld-linux.so.2`. The full libc installation replaces the
   temporary stubs.
5. Build the shared GCC runtime, libatomic and libstdc++. Check the
   link trace to make sure the compiler resolves its startup objects
   and libraries inside the SDK.

A host compiler can accept `-march=i386` and still link a runtime that
contains later instructions. Verify the SDK itself as well as a target
program. On a Linux host that can execute 32-bit x86 binaries, use
`SDK_EXECUTE=1` to run the arithmetic, atomics and C++ checks with the
target loader.

```sh
TOOLCHAIN=/path/to/sdk SDK_EXECUTE=1 \
    prove tests/target-flags.t tests/sdk-link.t tests/sdk-runtimes.t
```

## Target code and floating point

The target uses size optimization, i386 instructions and scheduling,
compact alignment and omitted frame pointers. The C++ unwind tables,
normal stack alignment and x87 calling convention are retained. The
build disables SIMD and CET and uses GNU symbol hashes and combined
dynamic relocations. On a system without a coprocessor, the kernel
emulates x87. Using `-msoft-float` would change the ABI.

Read `target-flags.txt` in the SDK or
`/usr/share/386linux/target-flags.txt` in the guest for the exact release
settings. The SDK keys its build on these settings, its source pins and
the port inputs. A package update outside GCC, binutils or glibc can
leave the SDK source pins intact. Userland cache keys also include
compiler and linker settings.

## Compare-and-exchange and CPU detection

The 386 predates CMPXCHG, which glibc's NPTL needs. The port supplies
8-, 16- and 32-bit helpers in `lib386atomic.a`. Shared operations use
the kernel's `ARCH_386LINUX_CMPXCHG32` service. It validates the user
mapping, handles copy-on-write and excludes interrupts during the
comparison and store. The helpers can run before libc or thread-local
storage is ready. On a 486 or later host without this kernel service,
they fall back to the hardware instruction.

The dhcpcd and OpenSSH seccomp policies allow `arch_prctl` with that
operation number. The separate libatomic build uses the same service
for narrow operations to avoid a call back into itself. Wider
operations use GCC's locks or guarded instruction dispatch. Use the
compiler runtime for atomic widths beyond glibc's 32-bit helpers.

The patched dynamic loader checks whether CPUID is available before
issuing it. glibc multiarch is disabled. A binary marked "Intel 80386"
can still contain newer instructions, so verify the port in the
original-386 [Bochs test](testing.md).
