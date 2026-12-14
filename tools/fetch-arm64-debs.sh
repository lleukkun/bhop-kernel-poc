#!/bin/sh
# Fetches the arm64 packages tools/arm64-debs.lock pins, for the Raspberry
# Pi's tree, from Ubuntu's ports archive: each checked against its SHA-256,
# and unpacked into build/arm64/debs/PACKAGE/ (the .deb kept beside it, so
# a second run fetches nothing).
set -eu
cd "$(dirname "$0")/.."
out=build/arm64/debs
mkdir -p $out
grep -v '^#' tools/arm64-debs.lock | while read -r name version path sha256; do
    [ -n "$name" ] || continue
    deb=$out/$(basename "$path")
    if [ ! -f "$deb" ]; then
        curl -sSfL -o "$deb.part" "https://ports.ubuntu.com/ubuntu-ports/$path"
        if ! echo "$sha256  $deb.part" | sha256sum -c --quiet - ; then
            echo "fetch-arm64-debs: $name $version: not the pinned SHA-256" >&2
            exit 1
        fi
        mv "$deb.part" "$deb"
        echo "fetched $name $version"
    fi
    echo "$sha256  $deb" | sha256sum -c --quiet -
    if [ "$(cat "$out/$name.unpacked" 2>/dev/null)" != "$sha256" ]; then
        rm -rf "${out:?}/$name"
        dpkg-deb -x "$deb" "$out/$name"
        echo "$sha256" > "$out/$name.unpacked"
    fi
done
