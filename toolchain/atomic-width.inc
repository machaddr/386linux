_Bool FN(compare)(volatile void *, void *, TYPE, int, int) ABI("__atomic_compare_exchange_") __attribute__((weak));
_Bool FN(compare)(volatile void *ptr, void *expected, TYPE desired, int success, int failure)
{
	TYPE wanted = *(TYPE *)expected;
	TYPE observed = update(ptr, WIDTH, COMPARE, wanted, desired);
	if (observed == wanted)
		return 1;
	*(TYPE *)expected = observed;
	return 0;
}

TYPE FN(exchange)(volatile void *, TYPE, int) ABI("__atomic_exchange_") __attribute__((weak));
TYPE FN(exchange)(volatile void *ptr, TYPE value, int order)
{
	return update(ptr, WIDTH, EXCHANGE, 0, value);
}

TYPE FN(sync_cas)(volatile void *, TYPE, TYPE) ABI("__sync_val_compare_and_swap_");
TYPE FN(sync_cas)(volatile void *ptr, TYPE wanted, TYPE value)
{
	return update(ptr, WIDTH, COMPARE, wanted, value);
}

_Bool FN(sync_bool_cas)(volatile void *, TYPE, TYPE) ABI("__sync_bool_compare_and_swap_");
_Bool FN(sync_bool_cas)(volatile void *ptr, TYPE wanted, TYPE value)
{
	return FN(sync_cas)(ptr, wanted, value) == wanted;
}

#define FETCH(op, name, result) \
	TYPE FN(fetch_ ## name)(volatile void *, TYPE, int) ABI("__atomic_fetch_" #name "_") __attribute__((weak)); \
	TYPE FN(fetch_ ## name)(volatile void *p, TYPE v, int order) \
	{ return update(p, WIDTH, op, 0, v); } \
	TYPE FN(sync_fetch_ ## name)(volatile void *, TYPE) ABI("__sync_fetch_and_" #name "_"); \
	TYPE FN(sync_fetch_ ## name)(volatile void *p, TYPE v) \
	{ return update(p, WIDTH, op, 0, v); } \
	TYPE FN(sync_ ## name ## _fetch)(volatile void *, TYPE) ABI("__sync_" #name "_and_fetch_"); \
	TYPE FN(sync_ ## name ## _fetch)(volatile void *p, TYPE v) \
	{ TYPE old = update(p, WIDTH, op, 0, v); return (result); }
FETCH(ADD, add, old + v)
FETCH(SUB, sub, old - v)
FETCH(AND, and, old & v)
FETCH(OR, or, old | v)
FETCH(XOR, xor, old ^ v)
FETCH(NAND, nand, ~(old & v))
#undef FETCH
