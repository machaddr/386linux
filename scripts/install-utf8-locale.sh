#!/usr/bin/env bash
# Generate the console locale with the target glibc's own localedef.
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: $0 TARGET_ROOT GLIBC_LOCALEDATA" >&2; exit 2; }
root=$(realpath -e -- "$1")
data=$(realpath -e -- "$2")
[[ -f $data/locales/C && -f $data/charmaps/UTF-8 ]] || {
    echo "Missing matching GNU libc locale sources in $data" >&2; exit 1;
}
mkdir -p "$root/usr/lib/locale"
I18NPATH="$data" "$root/lib/ld-linux.so.2" --inhibit-cache \
    --library-path "$root/lib:$root/usr/lib" "$root/usr/bin/localedef" \
    --no-archive -i C -f UTF-8 "$root/usr/lib/locale/C.utf8"
