/* Caps glibc's malloc arenas. Elsewhere there is nothing to cap, and it answers 1. */
#include <stdlib.h>
#if defined(__GLIBC__)
#include <malloc.h>
#endif

int bloodline_cap_arenas(int n) {
#if defined(__GLIBC__)
    return mallopt(M_ARENA_MAX, n);
#else
    (void)n;
    return 1;
#endif
}
