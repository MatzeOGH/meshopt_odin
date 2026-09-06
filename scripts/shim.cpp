// operator new/delete backed by malloc/free, so the static libraries need no
// C++ runtime (libstdc++ / libc++ / msvcprt).
#include <stddef.h>
#include <stdlib.h>

void *operator new(size_t n) { return malloc(n ? n : 1); }
void *operator new[](size_t n) { return malloc(n ? n : 1); }

void operator delete(void *p) noexcept { free(p); }
void operator delete[](void *p) noexcept { free(p); }
void operator delete(void *p, size_t) noexcept { free(p); }
void operator delete[](void *p, size_t) noexcept { free(p); }
