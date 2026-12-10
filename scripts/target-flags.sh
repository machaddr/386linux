# SPDX-License-Identifier: GPL-2.0-or-later
# Shared policy for code that runs on the target, including GCC's runtimes.
# Keep the normal i386 SysV stack and x87 ABI: -msoft-float and changing the
# incoming stack alignment would break calls into libc and loadable modules.
TARGET_CFLAGS='-Os -g0 -march=i386 -mtune=i386 -mno-mmx -mno-sse -mno-sse2 -mno-3dnow -fcf-protection=none -fomit-frame-pointer -falign-functions=1 -falign-jumps=1 -falign-loops=1 -falign-labels=1'
# GNU hash and combined relocations reduce the dynamic loader's startup work.
# Keep lazy binding and unwind tables for interactive startup and C++/GDB.
TARGET_LDFLAGS='-Wl,-O1,--as-needed,--hash-style=gnu,-z,combreloc'
export TARGET_CFLAGS TARGET_LDFLAGS
