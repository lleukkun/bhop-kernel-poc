// jit: runs code it wrote, as a JIT compiler does. It writes a function
// (return 42) into a page of its own, read-write, then makes the page
// read-execute with mprotect, has __builtin___clear_cache make the
// instruction cache see what it wrote (on AArch64 that reads CTR_EL0 and
// cleans and invalidates by address, at EL0: the kernel must allow it),
// and calls it. Then a second function into the same page, written over
// the first, to see that it is the new one that runs. Prints "jit: 42 7".
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>

#if defined(__aarch64__)
static const uint32_t ret42[] = { 0x52800540, 0xd65f03c0 };  // mov w0, #42; ret
static const uint32_t ret7[] = { 0x528000e0, 0xd65f03c0 };   // mov w0, #7; ret
#elif defined(__x86_64__)
static const uint8_t ret42[] = { 0xb8, 42, 0, 0, 0, 0xc3 };   // mov eax, 42; ret
static const uint8_t ret7[] = { 0xb8, 7, 0, 0, 0, 0xc3 };     // mov eax, 7; ret
#endif

static int run(char *page, const void *code, size_t len)
{
    if (mprotect(page, 4096, PROT_READ | PROT_WRITE) != 0) return -1;
    memcpy(page, code, len);
    if (mprotect(page, 4096, PROT_READ | PROT_EXEC) != 0) return -1;
    __builtin___clear_cache(page, page + len);
    return ((int (*)(void))(void *)page)();
}

int main(void)
{
    char *page = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (page == MAP_FAILED) {
        perror("jit: mmap");
        return 1;
    }
    int a = run(page, ret42, sizeof ret42);
    int b = run(page, ret7, sizeof ret7);
    printf("jit: %d %d\n", a, b);
    return a == 42 && b == 7 ? 0 : 1;
}
