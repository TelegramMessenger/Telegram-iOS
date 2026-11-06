// The budget's baseline (check_budget.py): probe.c's main and output without Lean.

#include <stdio.h>

int main(void) {
    printf("init_ns=0\n");
    printf("describe=%s\n", "1234567/64");
    printf("describeAll=%s\n", "1,2,3");
    printf("effects=%llu\n", 1ULL);
    printf("tag=%u pong=%llu\n", 0u, 2ULL);
    printf("classify=%u\n", 1u);
    return 0;
}
