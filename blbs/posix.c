#define _DEFAULT_SOURCE
#include "posix.h"

#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

int32_t blbs_get_byte(void *stream) {
    return fgetc(stream);
}

void *blbs_open_dir(const char *path) {
    return opendir(path);
}

char *blbs_next_dir(void *directory, int32_t *is_directory) {
    struct dirent *entry = readdir(directory);
    if (!entry) return NULL;
    *is_directory = entry->d_type == DT_DIR;
    return entry->d_name;
}

void blbs_close_dir(void *directory) {
    closedir(directory);
}

int64_t blbs_read_link(const char *path, char *buffer, int64_t capacity) {
    if (capacity < 0) return -1;
    return readlink(path, buffer, (size_t)capacity);
}

int64_t blbs_write_output(const char *buffer, int64_t length) {
    if (length < 0) return -1;
    ssize_t result;
    do {
        result = write(STDOUT_FILENO, buffer, (size_t)length);
    } while (result < 0 && errno == EINTR);
    return result;
}
