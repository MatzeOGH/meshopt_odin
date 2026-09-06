// Declarations for wasm_shim.cpp, force-included into every wasm translation unit.
#pragma once

#ifdef __wasm__

extern "C" {
float frexpf(float x, int *exp);
float ldexpf(float x, int exp);
float log2f(float x);
}

#endif
