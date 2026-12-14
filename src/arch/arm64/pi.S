/* What the bring-up kernel (pi.bhop) runs: user/hello.c, built for AArch64
 * Linux with musl by build.sh, in the image. */
    .section .rodata
    .balign 16
hello_elf:
    .incbin "build/arm64/hello"
hello_elf_end:

    .text
    .global user_image
user_image:
    adrp x0, hello_elf
    add x0, x0, :lo12:hello_elf
    ret

    .global user_image_size
user_image_size:
    adrp x0, hello_elf_end
    add x0, x0, :lo12:hello_elf_end
    adrp x1, hello_elf
    add x1, x1, :lo12:hello_elf
    sub x0, x0, x1
    ret
