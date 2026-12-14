#!/bin/sh
# Prints an assembly file with the file tree ROOT (build/arm64/root, say) in
# it, for a kernel image with no boot loader to load modules: each file
# page-aligned in .rodata.modules, and modules_table() (with
# modules_count() entries) pointing at them as Multiboot's list would,
# start, end and the string "FILE PATH LINKS..." (see os-run.sh: a symbolic
# link in the tree is one more path of its target's module). AArch64 only.
set -eu
root=${1:?usage: tools/modules-s.sh ROOT}
cd "$(dirname "$0")/.."
{ cd "$root" && { find . -type l -printf 'L %h/%l %p\n'; find . -type f -printf 'F %p\n' | sort; }; } |
awk -v root="$root" '
    $1 == "L" { links[$2] = links[$2] " " substr($3, 2); next }
    { n = count++; p = substr($2, 2)
      files[n] = root p; strs[n] = root p " " p links[$2] }
    END {
        print "    .section .rodata.modules, \"a\""
        for (i = 0; i < count; i++) {
            printf "    .balign 4096\nmod%d:\n    .incbin \"%s\"\nmod%d_end:\n", i, files[i], i
        }
        print "    .section .rodata"
        print "    .balign 8"
        print "table:"
        for (i = 0; i < count; i++) printf "    .quad mod%d, mod%d_end, str%d\n", i, i, i
        for (i = 0; i < count; i++) printf "str%d:\n    .asciz \"%s\"\n", i, strs[i]
        print "    .text"
        print "    .global modules_table, modules_count"
        print "modules_table:\n    adrp x0, table\n    add x0, x0, :lo12:table\n    ret"
        printf "modules_count:\n    mov x0, #%d\n    ret\n", count
    }'
