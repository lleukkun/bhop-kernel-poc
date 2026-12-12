#!/bin/sh
# Builds the user programs in ../build/user:
# - hello, upper, crash: static Linux x86-64 binaries against musl, with
#   zig's C compiler (from PyPI, pinned);
# - hello-glibc: hello.c linked dynamically against this machine's glibc,
#   with copies of its dynamic loader and libraries to load it with;
# - bhello: a BunnyHopper program, built as usual by $BHOPC if it is set
#   (it links glibc dynamically, with libm and libgcc_s).
set -eu
cd "$(dirname "$0")"
out=../build/user
mkdir -p "$out"
CC="uvx --from ziglang==0.13.0 python -m ziglang cc -target x86_64-linux-musl -static -O2 -Wall -Wextra"
for p in hello upper crash; do
    $CC -o "$out/$p" "$p.c"
done
cc -O2 -Wall -Wextra -o "$out/hello-glibc" hello.c
interp=$(readelf -lW "$out/hello-glibc" | sed -n 's/.*interpreter: \(.*\)]/\1/p')
cp -L "$interp" "$out/"
for lib in libc.so.6 libm.so.6 libgcc_s.so.1; do
    cp -L "$(cc -print-file-name=$lib)" "$out/"
done
if [ -n "${BHOPC:-}" ]; then
    "$BHOPC" build --opt=3 -o "$out/bhello" bhello.bhop
fi
echo "built $(cd "$out" && echo *)"
