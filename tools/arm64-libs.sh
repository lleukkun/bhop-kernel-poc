#!/bin/sh
# arm64-libs.sh [-s DIR]... DEST FILE...: copies into DEST every library
# the files need (their NEEDED entries, and those libraries' own, until
# none is missing) that isn't in DEST or anywhere under a DIR given with
# -s, from the unpacked arm64 packages in build/arm64/debs
# (tools/fetch-arm64-debs.sh). For the Raspberry Pi's trees, as there is
# no ldd for AArch64 here.
set -eu
debs=$(cd "$(dirname "$0")/.." && pwd)/build/arm64/debs
triple=aarch64-linux-gnu
have=
while [ "${1:-}" = -s ]; do
    have="$have $2"
    shift 2
done
dest=$1
shift
mkdir -p "$dest"
list=$(mktemp)
trap 'rm -f "$list"' EXIT
more=1
while [ -n "$more" ]; do
    more=
    for f in "$@" "$dest"/*.so*; do
        [ -f "$f" ] || continue
        readelf -dW "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'
    done | sort -u > "$list"
    while read -r name; do
        # shellcheck disable=SC2086
        [ -n "$(find "$dest" $have -name "$name" -print -quit)" ] && continue
        path=$(find "$debs"/*/usr/lib/$triple "$debs"/*/lib/$triple -maxdepth 1 -name "$name" 2>/dev/null | head -1)
        if [ -z "$path" ]; then
            echo "arm64-libs: no $name in the packages" >&2
            exit 1
        fi
        cp -L "$path" "$dest/$name"
        more=1
    done < "$list"
done
