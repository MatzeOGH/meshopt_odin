// Float math routines meshoptimizer needs that vendor:libc-shim does not have.
#include <math.h>

#include "wasm_libc.h"

#ifdef __wasm__

// x = mantissa * 2^exp, mantissa in [0.5, 1); done on the bit pattern.
extern "C" float frexpf(float x, int *exp)
{
	unsigned int u;
	__builtin_memcpy(&u, &x, 4);
	int ex = int((u >> 23) & 0xff);

	if (ex == 0)
	{
		if (x == 0.f)
		{
			*exp = 0;
			return x;
		}

		// Subnormal: scale into the normal range, then correct the exponent.
		x *= 33554432.f; // 2^25
		__builtin_memcpy(&u, &x, 4);
		ex = int((u >> 23) & 0xff) - 25;
	}
	else if (ex == 0xff) // inf/nan unchanged
	{
		*exp = 0;
		return x;
	}

	*exp = ex - 126;

	u = (u & 0x807fffffu) | 0x3f000000u;
	__builtin_memcpy(&x, &u, 4);
	return x;
}

extern "C" float ldexpf(float x, int exp)
{
	return float(ldexp(double(x), exp));
}

extern "C" float log2f(float x)
{
	return float(log2(double(x)));
}

#endif
