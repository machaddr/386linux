#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eux
export LC_ALL=C.UTF-8 TERM=linux
work=$(mktemp -d /tmp/386linux-cli.XXXXXXXX)
trap 'tmux -L 386qa kill-server 2>/dev/null || :; rm -rf "$work"' EXIT HUP INT TERM
cd "$work"
# Give Unix compress enough data to save space (status 2 means no savings).
for n in $(seq 1 128); do printf '386Linux archive probe\n'; done >input
for codec in lzop lzip brotli compress; do
    case "$codec" in
        lzip) "$codec" -0 -c <input >encoded ;;
        brotli) "$codec" -q 1 -c <input >encoded ;;
        *) "$codec" -c <input >encoded ;;
    esac
    "$codec" -dc <encoded >decoded
    cmp input decoded
done
7zz a -bd -y -mx=1 -md=512k -mmt=1 archive.7z input >/dev/null
mkdir extract
7zz x -bd -y -oextract archive.7z >/dev/null
cmp input extract/input
bsdtar -cf archive.tar input
bsdtar -xOf archive.tar input >decoded
cmp input decoded
bsdtar --format=zip -cf archive.zip input
bsdtar -xOf archive.zip input >decoded
cmp input decoded
printf 'old\r\n' >dos
dos2unix -q dos
test "$(wc -c <dos)" = 4
cp input duplicate
fdupes . >duplicates
grep 'duplicate' duplicates
printf 'sponge\n' | sponge input
grep -qx sponge input
pv -q input >copied
cmp input copied
strace -qq -o trace -e trace=execve /bin/true
grep execve trace
# Exercises i386 PTRACE_POKEUSER register stores, not just strace startup.
strace -qq -o injected -e inject=getpid:retval=386 bash --noprofile --norc -c 'test "$$" = 386'
grep INJECTED injected
tmux -L 386qa -f /dev/null new-session -d 'exec cat'
tmux -L 386qa list-sessions | grep '1 windows'
tmux -L 386qa kill-server
ipcalc -n 192.0.2.3/24 | grep 192.0.2.0
picocom --help >/dev/null
lftp --version
mc --version
irssi --version
lynx -version
nmap --version
tcpdump --version
ssh -V
printf 'CLI-TOOLS-PASS\n'
