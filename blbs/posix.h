#ifndef BLBS_POSIX_H
#define BLBS_POSIX_H

#include <stdint.h>

int32_t blbs_get_byte(void *stream);
void *blbs_open_dir(const char *path);
/* The returned name is borrowed until the next operation on this directory. */
char *blbs_next_dir(void *directory, int32_t *is_directory);
void blbs_close_dir(void *directory);
int64_t blbs_read_link(const char *path, char *buffer, int64_t capacity);
int64_t blbs_write_output(const char *buffer, int64_t length);

#endif
