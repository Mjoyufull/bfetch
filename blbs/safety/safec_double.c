#include <stdlib.h>

int main(void) {
    int *_Owned _Nullable cell = malloc(sizeof *cell);
    if (!cell) return 1;
    free(cell);
    free(cell);
    return 0;
}
