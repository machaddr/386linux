#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Capture the release's VGA screens in disposable QEMU sessions."""

import argparse
import json
import os
from pathlib import Path
import re
import select
import shutil
import socket
import string
import subprocess
import tempfile
import time


PROJECT = Path(__file__).resolve().parent.parent
KEYS = dict(zip(" /-.,;'=[]\\`", (
    "spc", "slash", "minus", "dot", "comma", "semicolon", "apostrophe",
    "equal", "bracket_left", "bracket_right", "backslash", "grave_accent",
)))
KEYS.update({char: f"shift-{key}" for char, key in zip(
    '!@#$%^&*()_+{}|:"<>?~',
    ('1', '2', '3', '4', '5', '6', '7', '8', '9', '0', 'minus', 'equal',
     'bracket_left', 'bracket_right', 'backslash', 'semicolon', 'apostrophe',
     'comma', 'dot', 'slash', 'grave_accent'),
)})
KEYS.update({char: f"shift-{char.lower()}" for char in string.ascii_uppercase})

CPP_EXAMPLE = """\
#include <array>
#include <cstddef>

template<std::size_t N>
class KeyQueue {
    static_assert(N > 0);
    std::array<unsigned char, N> keys{};
    std::size_t read = 0, count = 0;

public:
    constexpr bool push(unsigned char key) {
        if (count == N) return false;
        keys[(read + count) % N] = key;
        ++count;
        return true;
    }
    constexpr int pop() {
        if (count == 0) return -1;
        const int key = keys[read];
        read = (read + 1) % N;
        --count;
        return key;
    }
};
"""


class Console:
    def __init__(self, guest, monitor, directory):
        self.guest = guest
        self.monitor = monitor
        self.memory = directory / "vga-memory"
        self.read_reply()
        self.qmp("qmp_capabilities")

    def read_reply(self):
        if not select.select([self.monitor], [], [], 20)[0]:
            raise TimeoutError("QEMU monitor is unresponsive")
        line = self.monitor.readline()
        if not line:
            raise RuntimeError(f"QEMU exited during capture ({self.guest.poll()})")
        return json.loads(line)

    def qmp(self, command, **arguments):
        self.monitor.write((json.dumps({"execute": command, "arguments": arguments}) + "\n").encode())
        while True:
            reply = self.read_reply()
            if "error" in reply:
                raise RuntimeError(f"{command}: {reply['error']['desc']}")
            if "return" in reply:
                return reply["return"]

    def key(self, key):
        result = self.qmp("human-monitor-command", **{"command-line": f"sendkey {key} 10"})
        if result:
            raise RuntimeError(f"sendkey {key}: {result}")
        time.sleep(0.022)

    def command(self, value):
        for character in value:
            self.key(KEYS.get(character, character))
        self.key("ret")

    def write_file(self, name, contents):
        self.command(f"cat >{name} <<'END_OF_FILE'")
        for line in contents.splitlines():
            self.command(line)
        self.command("END_OF_FILE")

    def wait(self, pattern, seconds=100):
        match = re.compile(pattern)
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            self.qmp("pmemsave", val=0xB8000, size=32768, filename=str(self.memory))
            text = self.memory.read_bytes()[::2].decode("cp437")
            if match.search(text):
                return
            time.sleep(0.075)
        lines = [text[index:index + 80].rstrip(" \0") for index in range(0, len(text), 80)]
        visible = "\n".join(line for line in lines if line)
        raise TimeoutError(f"Screen did not contain {pattern!r}\n{visible[:4500]}")

    def capture(self, output, name, pattern, seconds=100):
        self.wait(pattern, seconds)
        path = output / f"386linux-{name}.png"
        self.qmp("screendump", filename=str(path), format="png")
        if path.read_bytes()[:8] != b"\x89PNG\r\n\x1a\n":
            raise RuntimeError(f"QEMU did not write a PNG to {path}")
        print(path.name, flush=True)


def run_guest(image, output, cpu, memory, scenes, network=False):
    with tempfile.TemporaryDirectory(prefix="386linux-vga-") as temporary:
        directory = Path(temporary)
        address = directory / "qmp"
        nic = "user,model=ne2k_pci,ipv6=off,restrict=on" if network else "none"
        args = ["qemu-system-i386", "-machine", "pc", "-accel", "tcg,tb-size=32,thread=single",
                "-cpu", cpu, "-m", str(memory), "-display", "none", "-nic", nic,
                "-monitor", "none", "-qmp", f"unix:{address},server=on,wait=on",
                "-serial", "none", "-no-reboot", "-snapshot",
                "-drive", f"file={str(image).replace(',', ',,')},format=raw,if=ide"]
        with subprocess.Popen(args, stdin=subprocess.DEVNULL) as guest:
            try:
                with socket.socket(socket.AF_UNIX) as connection:
                    for _ in range(200):
                        try:
                            connection.connect(str(address))
                        except (FileNotFoundError, ConnectionRefusedError):
                            if guest.poll() is not None:
                                raise RuntimeError(f"QEMU exited ({guest.returncode})")
                            time.sleep(0.025)
                        else:
                            break
                    else:
                        raise TimeoutError("QEMU did not open its monitor socket")
                    with connection.makefile("rwb", buffering=0) as monitor:
                        scenes(Console(guest, monitor, directory), output)
            finally:
                guest.terminate()
                try:
                    guest.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    guest.kill()
                    guest.wait()


def console_scenes(tty, output):
    tty.capture(output, "syslinux-boot-menu", r"boot: ")
    tty.key("ret")
    tty.wait(r"386Linux console ready.*386linux:~# ")
    kernel_scene(tty, output)
    tty.command("clear; printf '\\n  Kernel: %s (%s)\\n' \"$(uname -r)\" \"$(uname -m)\"; "
                "printf '  C library: %s\\n\\n' \"$(getconf GNU_LIBC_VERSION)\"; "
                "awk '/^(MemTotal|MemAvailable|SwapTotal):/ {printf \"  %-14s %6d KiB\\n\", $1, $2}' /proc/meminfo; "
                "printf '\\n'; df -h --output=source,size,used,avail,target / /boot | sed 's/^/  /'")
    tty.capture(output, "gnu-shell", r"Kernel: .*C library: glibc.*SwapTotal:.*\/boot +386linux:")
    tty.command("clear; ls -ld /bin /boot /etc /lib /sbin /usr/bin/vim /usr/bin/python3 /usr/bin/dash")
    tty.capture(output, "ls-colors", r"/usr/bin/vim +386linux:")
    tty.command("printf '%s\\n' '# Console' 'COM1: 9600 8N1' 'Check RAM: free -m' 'Check swap: cat /proc/swaps' > console.txt")
    tty.command("nano console.txt; echo nano-closed")
    tty.capture(output, "nano-editor", r"\^G Help.*\^X Exit")
    tty.key("ctrl-x")
    tty.wait(r"nano-closed +386linux:~# ")
    cpp_scene(tty, output)
    tty.command("clear; modprobe ne2k-pci; iface=$(ip -o link | awk -F': ' '$2 != \"lo\" {print $2; exit}'); "
                'ip -br link; dhcpcd -4 -w -t 25 "$iface"; ip -4 -br address; ip route')
    tty.capture(output, "ipv4-network", r"10\.0\.2\.0/24 dev .+386linux:")
    tty.command("clear; printf '\\n  Memory and swap\\n\\n'; "
                "grep -E '^(MemTotal|MemAvailable|SwapTotal):' /proc/meminfo | sed 's/^/  /'; "
                "printf '\\n'; swapon --show=NAME,TYPE,SIZE,USED | sed 's/^/  /'")
    tty.capture(output, "ram-and-swap", r"/swapfile +file +6[34](?:\.\d+)?M.*386linux:")

    tty.command("clear; mandoc -T ascii -O width=70 /usr/share/man/man1/dash.1 | less; echo manual-closed")
    tty.capture(output, "dash-manual", r"DASH\(1\).*NAME.*dash")
    tty.key("q")
    tty.wait(r"manual-closed +386linux:~# ")
    archive_and_git_scenes(tty, output)
    midnight_commander_scenes(tty, output)


def kernel_scene(tty, output):
    tty.command("dmesg -n 3; clear; printf '\\n  Kernel boot log\\n\\n'; "
                "dmesg | sed -E 's/^\\[[^]]*\\] *//' | "
                "grep -E '^(Linux version|CPU:|Memory:|ata[1-2]: PATA|ata1.00: Model|sda:|"
                "VFS: Mounted root|devtmpfs: mounted|EXT4-fs|Adding .* swap)' "
                "| sed -E 's/^(Linux version [^ ]+).*/\\1/' | fold -s -w 74 | sed 's/^/  /'")
    tty.capture(output, "kernel-startup", r"Kernel boot log.*VFS: Mounted root.*Adding.*swap.*386linux:")


def cpp_scene(tty, output):
    tty.write_file("keyqueue.cpp", CPP_EXAMPLE)
    tty.command("vim -c 'set number' keyqueue.cpp; echo vim-closed")
    tty.capture(output, "vim-cpp", r"class KeyQueue.*keys\[\(read \+ count\) % N\].*return key;.*24 \};")
    tty.key("esc")
    tty.command(":q")
    tty.wait(r"vim-closed +386linux:~# ")


def archive_and_git_scenes(tty, output):
    tty.command("mkdir -p console/config; cp console.txt keyqueue.cpp console/; "
                "cp /etc/fstab /etc/hosts /etc/modules console/config/; "
                "tar -czf console.tgz console; clear; printf '\\n  Archive: console.tgz\\n\\n'; "
                "tar -tzvf console.tgz | sed 's/^/  /'; "
                "printf '\\n  Compressed size: %s bytes\\n' \"$(stat -c %s console.tgz)\"; "
                "gzip -t console.tgz && tar -dzf console.tgz && printf '  Archive verified\\n'")
    tty.capture(output, "archive-tools", r"Archive: console\.tgz.*console/config/modules.*Archive verified.*386linux:")
    tty.command("source_dir=$PWD; git init -q -b main /tmp/git-demo; cd /tmp/git-demo; "
                "git config user.name 386Linux; git config user.email local@example.invalid; "
                "cp \"$source_dir/console.txt\" .; git add console.txt; git commit -qm 'Document the serial console'; "
                "cp \"$source_dir/keyqueue.cpp\" .; git add keyqueue.cpp; git commit -qm 'Add a fixed-capacity key queue'")
    tty.command("printf '\\nCheck the boot disk.\\n' >>console.txt; clear; "
                "printf '\\n  Working tree\\n\\n'; git status --short --branch; "
                "printf '\\n  Recent commits\\n\\n'; git --no-pager log --graph --oneline; "
                "printf '\\n  Uncommitted changes\\n\\n'; git --no-pager diff --stat")
    tty.capture(output, "git-console", r"Working tree.*M console\.txt.*Add a fixed-capacity key queue.*"
                r"Document the serial console.*1 file changed.*386linux:")


def midnight_commander_scenes(tty, output):
    tty.command("mkdir -p /tmp/project /tmp/backup; cp /etc/fstab /etc/hosts /etc/modules /tmp/project; "
                "cp /etc/hostname /tmp/backup; printf '%s\\n' '386Linux console notes' '' "
                "'Serial console    COM1, 9600 8N1' 'Memory and swap   free -m' "
                "'Mounted disks     df -h' 'Network address   ip -br address' "
                "'Kernel log        dmesg | less' > /tmp/project/console.txt; "
                "clear; mc -a -u /tmp/project /tmp/backup")
    tty.wait(r"1Help +2Menu +3View +4Edit +5Copy")
    tty.key("home")
    tty.key("down")
    time.sleep(0.6)
    tty.capture(output, "midnight-commander", r"/tmp/project.*?/tmp/backup.*?1Help +2Menu +3View")
    tty.key("f3")
    notes = r"/tmp/project/console\.txt.*386Linux console notes.*Kernel log.*dmesg \| less"
    tty.wait(notes)
    time.sleep(0.6)
    tty.capture(output, "mc-viewer", notes)
    tty.key("f10")
    tty.wait(r"1Help +2Menu +3View +4Edit +5Copy")
    tty.key("f5")
    copy = r"Copy file.*console\.txt.*?/tmp/backup"
    tty.wait(copy)
    time.sleep(0.6)
    tty.capture(output, "mc-copy", copy)


def no_fpu_scene(tty, output):
    tty.wait(r"boot: ")
    tty.key("ret")
    tty.wait(r"386Linux console ready.*386linux:~# ")
    tty.command("dmesg -n 3; grep '^fpu[[:space:]]' /proc/cpuinfo")
    tty.wait(r"fpu\s*: no +386linux:~# ")
    # Show process names instead of long command lines in the 80-column view.
    tty.command("printf '%s\\n' 'screen:Main=PID USER M_RESIDENT PERCENT_CPU PERCENT_MEM COMM' "
                "'.sort_key=PERCENT_CPU' 'hide_kernel_threads=1' > /tmp/gallery-htoprc; "
                "HTOPRC=/tmp/gallery-htoprc htop -d 10")
    tty.wait(r"Tasks:.*PID.*COMM.*\binit\b")
    time.sleep(1.25)
    tty.capture(output, "top-no-fpu", r"Tasks:.*PID.*COMM.*\binit\b")


def development_scenes(tty, output):
    tty.wait(r"boot: ")
    tty.key("ret")
    tty.wait(r"386Linux console ready.*386linux:~# ")
    tty.command("dmesg -n 3; printf '%s\\n' '#include <stdio.h>' 'int main(void) { puts(\"Hello from 386Linux\"); }' > hello.c")
    tty.command("clear; printf '\\n  Native C compiler\\n\\n'; gcc --version | head -n 1; "
                "gcc -Os hello.c -o hello && ./hello")
    tty.capture(output, "native-gcc", r"Hello from 386Linux +386linux:", 180)
    tty.command("printf '%s\\n' 'cmake_minimum_required(VERSION 3.22)' 'project(hello C)' "
                "'add_executable(hello hello.c)' 'enable_testing()' 'add_test(NAME hello COMMAND hello)' > CMakeLists.txt")
    tty.command("clear; cmake -S . -B build && cmake --build build && ctest --test-dir build")
    tty.capture(output, "native-cmake", r"100% tests passed.*386linux:", 240)
    tty.command("clear; python3 -q")
    tty.wait(r">>> ")
    tty.command("import sqlite3; print(sqlite3.sqlite_version)")
    tty.wait(r"sqlite_version\) +3\.\d+\.\d+ +>>> ")
    tty.command("db = sqlite3.connect(':memory:')")
    tty.wait(r"':memory:'\) +>>> ")
    tty.command("db.execute('select 386, 486').fetchone()")
    tty.capture(output, "python-sqlite", r"\(386, 486\) +>>> ")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", type=Path, default=PROJECT / "dist/386linux-7.3.0.img")
    args = parser.parse_args()
    image = args.image.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="386linux-screenshots-") as temporary:
        output = Path(temporary)
        run_guest(image, output, "486", 16, console_scenes, network=True)
        run_guest(image, output, "486,-fpu", 16, no_fpu_scene)
        run_guest(image, output, "486", 64, development_scenes)
        for destination in (PROJECT / "assets", PROJECT / "website/assets"):
            destination.mkdir(parents=True, exist_ok=True)
            for screenshot in sorted(output.glob("*.png")):
                target = destination / screenshot.name
                temporary_target = target.with_suffix(".png.tmp")
                shutil.copyfile(screenshot, temporary_target)
                os.replace(temporary_target, target)


if __name__ == "__main__":
    main()
