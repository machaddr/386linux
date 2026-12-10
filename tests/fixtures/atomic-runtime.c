/* Exercise the shared ABI, rather than compiler-linked static CAS helpers. */
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>

static uint64_t counter;
static uint64_t (*add64)(volatile void *, uint64_t, int);

static void *increment(void *unused)
{
    (void)unused;
    for (unsigned int n = 0; n < 1000; n++)
        add64(&counter, 1, __ATOMIC_SEQ_CST);
    return NULL;
}

#define CHECK_WIDTH(N, TYPE)                                                   \
static int check##N(void *library)                                             \
{                                                                             \
    _Bool (*compare)(volatile void *, void *, TYPE, int, int) =                 \
        dlsym(library, "__atomic_compare_exchange_" #N);                        \
    TYPE (*add)(volatile void *, TYPE, int) =                                  \
        dlsym(library, "__atomic_fetch_add_" #N);                               \
    TYPE (*flip)(volatile void *, TYPE, int) =                                 \
        dlsym(library, "__atomic_fetch_xor_" #N);                               \
    TYPE value = 3, expected = 3;                                             \
    if (!compare || !add || !flip) return 1;                                   \
    if (!compare(&value, &expected, 9, 5, 5) || value != 9) return 2;            \
    expected = 99;                                                            \
    if (compare(&value, &expected, 0, 5, 5) || expected != 9) return 3;          \
    if (add(&value, 4, 5) != 9 || value != 13) return 4;                       \
    if (flip(&value, 3, 5) != 13 || value != 14) return 5;                     \
    return 0;                                                                 \
}

CHECK_WIDTH(1, uint8_t)
CHECK_WIDTH(2, uint16_t)
CHECK_WIDTH(4, uint32_t)
CHECK_WIDTH(8, uint64_t)

int main(void)
{
    void *library = dlopen("libatomic.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    if (check1(library) || check2(library) || check4(library) || check8(library))
        return 2;
    add64 = dlsym(library, "__atomic_fetch_add_8");
    pthread_t threads[2];
    for (unsigned int n = 0; n < 2; n++)
        if (pthread_create(&threads[n], NULL, increment, NULL)) return 3;
    for (unsigned int n = 0; n < 2; n++)
        if (pthread_join(threads[n], NULL)) return 4;
    if (counter != 2000) return 5;
    dlclose(library);
    puts("ATOMIC-RUNTIME-PASS");
    return 0;
}
