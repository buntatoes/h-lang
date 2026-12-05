#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static int64_t count_primes(size_t limit) {
    uint8_t *is_comp = (uint8_t *)calloc(limit + 1, 1);
    for (size_t i = 2; i * i <= limit; i++) {
        if (is_comp[i] == 0) {
            for (size_t j = i * i; j <= limit; j += i) {
                is_comp[j] = 1;
            }
        }
    }
    int64_t cnt = 0;
    for (size_t k = 2; k <= limit; k++) {
        if (is_comp[k] == 0) cnt++;
    }
    free(is_comp);
    return cnt;
}

int main(void) {
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    int64_t n = count_primes(10000000);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double ms = ((t1.tv_sec - t0.tv_sec) * 1e9 + (t1.tv_nsec - t0.tv_nsec)) / 1e6;
    printf("C sieve(10M): count=%lld time_ms=%.3f\n", (long long)n, ms);
    return 0;
}
