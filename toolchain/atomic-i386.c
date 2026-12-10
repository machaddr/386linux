/* GCC's out-of-line atomic ABI for the original 386. No TLS or libc calls:
 * the dynamic linker needs these operations before it can relocate libc.
 * See kernel/patches/0010-userspace-i386-cas.patch for the kernel ABI.
 */
typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;

#include "cas-i386.h"

enum operation { COMPARE, EXCHANGE, ADD, SUB, AND, OR, XOR, NAND };

static u32 update(volatile void *ptr, unsigned int width, enum operation op,
		  u32 expected, u32 arg)
{
	unsigned long addr = (unsigned long)ptr;
	volatile u32 *word = (volatile u32 *)(addr & ~3UL);
	unsigned int shift = (addr & 3U) * 8;
	u32 mask = ~0U >> ((4 - width) * 8);
	u32 previous = *word;

	for (;;) {
		u32 field = (previous >> shift) & mask;
		u32 next, observed;
		switch (op) {
		case COMPARE:
			next = field == expected ? arg : field;
			break;
		case EXCHANGE: next = arg; break;
		case ADD: next = field + arg; break;
		case SUB: next = field - arg; break;
		case AND: next = field & arg; break;
		case OR: next = field | arg; break;
		case XOR: next = field ^ arg; break;
		case NAND: next = ~(field & arg); break;
		default: __builtin_unreachable();
		}
		next = (previous & ~(mask << shift)) | ((next & mask) << shift);
		observed = __386linux_cas32(word, previous, next);
		if (observed == previous)
			return field;
		previous = observed;
	}
}

/* Assembler aliases give each routine the precise compiler ABI symbol while
 * keeping the implementation independent of GCC's special builtin names.
 */
#define NAME2(x, n) x ## n
#define NAME(x, n) NAME2(x, n)
#define STR2(x) #x
#define STR(x) STR2(x)
#define FN(x) NAME(x, WIDTH)
#define ABI(x) __asm__(x STR(WIDTH))
#define TYPE u8
#define WIDTH 1
#include "atomic-width.inc"
#undef WIDTH
#undef TYPE
#define TYPE u16
#define WIDTH 2
#include "atomic-width.inc"
#undef WIDTH
#undef TYPE
#define TYPE u32
#define WIDTH 4
#include "atomic-width.inc"
