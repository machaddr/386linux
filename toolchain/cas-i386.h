/* Shared by the libc/compiler helpers and GNU libatomic's 386 backend. */
#ifndef LINUX386_CAS_H
#define LINUX386_CAS_H

static unsigned int
__386linux_cas32(volatile unsigned int *address, unsigned int expected,
                  unsigned int replacement)
{
	struct {
		volatile unsigned int *address;
		unsigned int expected, replacement, observed;
	} request = { address, expected, replacement, 0 };
	int status;
	/* Exchange EBX with EDI to preserve the PIC global offset table. */
	__asm__ volatile ("xchgl %%edi, %%ebx; int $0x80; xchgl %%edi, %%ebx"
		: "=a" (status) : "0" (384), "D" (0x38600001), "c" (&request)
		: "memory", "cc");
	if (!status)
		return request.observed;
	if (status == -22 || status == -38) {
		/* A stock 486+ kernel can run SDK probes on the build machine. */
		__asm__ volatile ("lock; cmpxchgl %2, %1"
			: "+a" (expected), "+m" (*address) : "r" (replacement)
			: "cc", "memory");
		return expected;
	}
	__asm__ volatile ("hlt");
	__builtin_unreachable();
}


#endif
