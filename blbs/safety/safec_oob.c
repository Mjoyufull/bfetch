#include <stdlib.h>

int main(int argc, const char *__null_terminated _Static const *__counted_by(argc) argv) {
    int cells[1] = {42};
    if (argc != 2) return 2;
    long offset = strtol(argv[1], 0, 10);
    return cells[offset] == 42 ? 0 : 3;
}
