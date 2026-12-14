#include <stdlib.h>

int main(void) {
    int *_Owned _Nullable cell = malloc(sizeof *cell);
    if (!cell) return 1;
    *cell = 42;
    free(cell);
    return *cell == 42 ? 0 : 1;
}
