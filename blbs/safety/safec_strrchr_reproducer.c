#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>

int main(void) {
    const char *__null_terminated _Nullable path = getenv("SHELL");
    if (!path) return 0;
    return strrchr(path, '/') != 0;
}
