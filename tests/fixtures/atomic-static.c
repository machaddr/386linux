/* Legacy __sync helpers and GNU libatomic must coexist in a static link. */
#include <stdint.h>
#include <stdatomic.h>
int main(void)
{
    _Atomic uint64_t wide = 0;
    unsigned int narrow = 0;
    return atomic_fetch_add(&wide, 386) != 0 || wide != 386 ||
           __sync_add_and_fetch(&narrow, 486) != 486;
}
