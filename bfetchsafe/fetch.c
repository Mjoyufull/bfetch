#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "artwork.h"

enum mode { BEDROCK, GENTOO, CACHYOS, ENDEAVOUROS };
enum { FIELD_MAX = 255, OUTPUT_MAX = 16384, INVALID = -1 };
typedef const char *__null_terminated _Nullable cstring;
struct field { char bytes[FIELD_MAX]; size_t len; };

static struct field empty_field(void) {
    struct field f = {0};
    return f;
}

static void append(struct field *out, size_t length, const char *__counted_by(length) text) {
    size_t available = FIELD_MAX - out->len;
    size_t limit = length < available ? length : available;
    for (size_t i = 0; i < limit; ++i) out->bytes[out->len++] = text[i];
}

static void append_string(struct field *out, const char *__null_terminated text) {
    for (; *text && out->len < FIELD_MAX; ++text)
        out->bytes[out->len++] = *text;
}

static struct field field_string(const char *__null_terminated text) {
    struct field result = {0};
    append_string(&result, text);
    return result;
}

static struct field field_bytes(size_t length, const char *__counted_by(length) text) {
    struct field result = {0};
    for (size_t i = 0; i < length && i < FIELD_MAX && text[i]; ++i)
        result.bytes[result.len++] = text[i];
    return result;
}

static int open_root(const char *__null_terminated path _Noescape) {
    cstring root = getenv("BFETCH_ROOT");
    if (!root || !root[0]) return open(path, O_RDONLY | O_CLOEXEC);
    char full[4096] = {0};
    int length = snprintf(full, sizeof full, "%s%s", root, path);
    if (length < 0 || (size_t)length >= sizeof full) return INVALID;
    return open(full, O_RDONLY | O_CLOEXEC);
}

static size_t read_file(const char *__null_terminated path _Noescape, size_t capacity,
                        char *__counted_by(capacity) data) {
    int fd = open_root(path);
    if (fd < 0) return 0;
    ssize_t length = read(fd, data, capacity);
    close(fd);
    if (length <= 0 || (size_t)length > capacity) return 0;
    for (size_t i = 0; i < (size_t)length; ++i)
        if (data[i] == 0) return i;
    return (size_t)length;
}

static size_t locate(size_t length, const char *__counted_by(length) data,
                     const char *__null_terminated needle, bool insensitive) {
    size_t width = strlen(needle);
    if (!width || width > length) return length;
    for (size_t i = 0; i <= length - width; ++i) {
        size_t j = 0;
        for (; j < width; ++j) {
            unsigned char a = (unsigned char)data[i + j];
            unsigned char b = (unsigned char)__null_terminated_to_indexable(needle)[j];
            if (insensitive ? tolower(a) != tolower(b) : a != b) break;
        }
        if (j == width) return i;
    }
    return length;
}

static struct field trimmed(size_t length, const char *__counted_by(length) data) {
    size_t first = 0;
    while (first < length && isspace((unsigned char)data[first])) ++first;
    size_t last = length;
    while (last > first && isspace((unsigned char)data[last - 1])) --last;
    return field_bytes(last - first, data + first);
}

static struct field value(size_t length, const char *__counted_by(length) data,
                          const char *__null_terminated key) {
    size_t start = locate(length, data, key, false);
    if (start == length) return empty_field();
    start += strlen(key);
    size_t end = start;
    while (end < length && data[end] != '\n') ++end;
    return trimmed(end - start, data + start);
}

static uint64_t number(size_t length, const char *__counted_by(length) data, unsigned base) {
    size_t i = 0;
    while (i < length && isspace((unsigned char)data[i])) ++i;
    if (base == 16 && length - i >= 2 && data[i] == '0' && (data[i+1] == 'x' || data[i+1] == 'X')) i += 2;
    uint64_t result = 0;
    for (; i < length; ++i) {
        unsigned int c = (unsigned int)tolower((unsigned char)data[i]);
        unsigned int digit;
        if (c >= '0' && c <= '9') digit = c - '0';
        else if (c >= 'a' && c <= 'f') digit = c - 'a' + 10;
        else break;
        if (digit >= base) break;
        if (result > (UINT64_MAX - digit) / base) return 0;
        result = result * base + digit;
    }
    return result;
}

static uint64_t field_number(struct field f, unsigned base) {
    return number(f.len, f.bytes, base);
}

static struct field distro(enum mode *detected) {
    char text[1023] = {0};
    size_t length = read_file("/etc/os-release", sizeof text, text);
    *detected = BEDROCK;
    if (locate(length, text, "cachyos", true) < length) *detected = CACHYOS;
    else if (locate(length, text, "gentoo", true) < length) *detected = GENTOO;
    else if (locate(length, text, "bedrock", true) == length &&
             locate(length, text, "endeavour", true) < length) *detected = ENDEAVOUROS;
    size_t start = locate(length, text, "PRETTY_NAME=\"", false);
    if (start < length) {
        start += sizeof "PRETTY_NAME=\"" - 1;
        for (size_t end = start; end < length; ++end)
            if (text[end] == '"') {
                if (end > start) return field_bytes(end - start, text + start);
                break;
            }
    }
    return field_string("Linux");
}

static struct field uptime(void) {
    char data[63] = {0}, text[64] = {0};
    size_t length = read_file("/proc/uptime", sizeof data, data);
    if (!length) return field_string("Unknown");
    uint64_t minutes = number(length, data, 10) / 60;
    uint64_t hours = minutes / 60;
    if (hours >= 24)
        snprintf(text, sizeof text, "%llud %lluh %llum", (unsigned long long)(hours / 24),
                 (unsigned long long)(hours % 24), (unsigned long long)(minutes % 60));
    else
        snprintf(text, sizeof text, "%lluh %llum", (unsigned long long)hours, (unsigned long long)(minutes % 60));
    return field_bytes(sizeof text, text);
}

static struct field memory(void) {
    char data[2047] = {0}, text[64] = {0};
    size_t length = read_file("/proc/meminfo", sizeof data, data);
    if (!length) return field_string("Unknown");
    uint64_t total = field_number(value(length, data, "MemTotal:"), 10);
    uint64_t available = field_number(value(length, data, "MemAvailable:"), 10);
    uint64_t used = available > total ? 0 : total - available;
    snprintf(text, sizeof text, "%.2f GiB / %.2f GiB", (double)used / 1048576.0, (double)total / 1048576.0);
    return field_bytes(sizeof text, text);
}

static struct field basename_bytes(size_t length, const char *__counted_by(length) text) {
    size_t first = length;
    while (first && text[first - 1] != '/') --first;
    return field_bytes(length - first, text + first);
}

static struct field shell(void) {
    cstring name = getenv("SHELL");
    if (!name) return field_string("Unknown");
    return basename_bytes(strlen(name), __null_terminated_to_indexable(name));
}

static uint64_t parent(const char *__null_terminated path _Noescape) {
    char data[511] = {0};
    size_t length = read_file(path, sizeof data, data);
    for (size_t end = length; end > 0; --end)
        if (data[end - 1] == ')' && length - end > 3)
            return number(length - end - 3, data + end + 3, 10);
    return 0;
}

// POSIX readlink writes at most capacity bytes and retains neither buffer.
__unsafe static ssize_t read_link(const char *__null_terminated path _Noescape,
                                  size_t capacity, char *__counted_by(capacity) data) {
    return readlink(path, data, capacity);
}

static struct field process_name(uint64_t pid) {
    char path[4096] = {0}, target[255] = {0};
    cstring root = getenv("BFETCH_ROOT");
    int length = snprintf(path, sizeof path, "%s/proc/%llu/exe", root ? root : "", (unsigned long long)pid);
    if (length < 0 || (size_t)length >= sizeof path) return empty_field();
    ssize_t used = read_link(path, sizeof target, target);
    if (used <= 0 || (size_t)used > sizeof target) return empty_field();
    return basename_bytes((size_t)used, target);
}

static bool field_equals(struct field f, const char *__null_terminated text) {
    return f.len == strlen(text) && locate(f.len, f.bytes, text, false) == 0;
}

static struct field terminal(void) {
    cstring term = getenv("TERM_PROGRAM");
    if (term) return field_string(term);
    uint64_t pid = parent("/proc/self/stat");
    struct field name = process_name(pid);
    if (field_equals(name, "bash") || field_equals(name, "zsh") ||
        field_equals(name, "fish") || field_equals(name, "sh")) {
        char path[64] = {0};
        snprintf(path, sizeof path, "/proc/%llu/stat", (unsigned long long)pid);
        name = process_name(parent(path));
    }
    if (name.len) return name;
    term = getenv("TERM");
    return field_string(term ? term : "Unknown");
}

static unsigned long long cpu_threads(void) {
    char data[1023] = {0};
    size_t length = read_file("/sys/devices/system/cpu/online", sizeof data, data);
    size_t start = 0;
    unsigned long long result = 0;
    for (size_t i = 0; i <= length; ++i) {
        if (i < length && data[i] != ',') continue;
        size_t width = i - start;
        if (width) {
            size_t dash = locate(width, data + start, "-", false);
            uint64_t low = number(dash, data + start, 10);
            uint64_t high = dash == width ? low : number(width - dash - 1, data + start + dash + 1, 10);
            if (high >= low && high < 1048576) result += high - low + 1;
        }
        start = i + 1;
    }
    return result ? result : 1;
}

static size_t cpu_keyword(size_t length, const char *__counted_by(length) text) {
    static const char *__null_terminated _Static const words[] = {
        "Six-Core", "Eight-Core", "Quad-Core", "Twelve-Core", "Sixteen-Core", "24-Core",
        "32-Core", "64-Core", "6-Core", "8-Core", "12-Core", "16-Core", "-Core", "Core",
        "Processor", "with Radeon Graphics", "with Graphics",
    };
    for (size_t j = 0; j < sizeof words / sizeof words[0]; ++j) {
        size_t width = strlen(words[j]);
        if (width <= length && locate(width, text, words[j], true) == 0) return width;
    }
    return 0;
}

static struct field cpu(void) {
    char data[4095] = {0}, frequency[31] = {0}, text[64] = {0};
    size_t length = read_file("/proc/cpuinfo", sizeof data, data);
    struct field model = value(length, data, "model name");
    if (!model.len) model = value(length, data, "Hardware");
    if (!model.len) model = value(length, data, "Processor");
    model = value(model.len, model.bytes, ":");
    if (!model.len) return field_string("Unknown Processor");
    struct field result = {0};
    for (size_t i = 0; i < model.len && model.bytes[i] != '@' && result.len < 192;) {
        size_t skip = cpu_keyword(model.len - i, model.bytes + i);
        if (skip) { i += skip; continue; }
        char c = model.bytes[i++];
        if (c != ' ' || (result.len && result.bytes[result.len - 1] != ' '))
            result.bytes[result.len++] = c;
    }
    while (result.len) {
        char c = result.bytes[result.len - 1];
        if (c != ' ' && c != '-' && c != '/' &&
            !(isdigit((unsigned char)c) && result.len > 1 && result.bytes[result.len - 2] == ' ')) break;
        --result.len;
    }
    length = read_file("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", sizeof frequency, frequency);
    uint64_t speed = number(length, frequency, 10);
    unsigned long long threads = cpu_threads();
    if (speed > 100000) snprintf(text, sizeof text, " (%llu) @ %.2f GHz", threads, (double)speed / 1000000.0);
    else snprintf(text, sizeof text, " (%llu)", threads);
    append(&result, strnlen(text, sizeof text), text);
    return result;
}

static size_t directory(const char *__null_terminated path _Noescape, bool dpkg, bool gentoo, bool *opened) {
    char full[4096] = {0};
    cstring root = getenv("BFETCH_ROOT");
    int length = snprintf(full, sizeof full, "%s%s", root ? root : "", path);
    if (length < 0 || (size_t)length >= sizeof full) return 0;
    DIR *_Owned _Nullable dir = opendir(full);
    if (!dir) return 0;
    *opened = true;
    size_t count = 0;
    while (true) {
        struct dirent *_Nullable entry = readdir(dir);
        if (!entry) break;
        if (entry->d_name[0] == '.') continue;
        if (gentoo) {
            if (entry->d_type == DT_DIR) {
                char category[1024] = {0};
                char name[sizeof entry->d_name] = {0};
                for (size_t i = 0; i + 1 < sizeof name && entry->d_name[i]; ++i)
                    name[i] = entry->d_name[i];
                int used = snprintf(category, sizeof category, "%s/%s", path, name);
                bool category_open = false;
                if (used > 0 && (size_t)used < sizeof category)
                    count += directory(category, false, false, &category_open);
            }
        } else if (!dpkg) {
            ++count;
        } else {
            size_t width = strlen(entry->d_name);
            if (width > 5 && locate(5, entry->d_name + width - 5, ".list", false) == 0) ++count;
        }
    }
    closedir(dir);
    return count;
}

static size_t manifest(const char *__null_terminated path _Noescape, const char *__null_terminated needle) {
    size_t width = strlen(needle);
    if (width == 0 || width > 13) return 0;
    int fd = open_root(path);
    if (fd < 0) return 0;
    char data[8192 + 13] = {0};
    size_t count = 0, carry = 0;
    for (;;) {
        ssize_t n = read(fd, data + carry, sizeof data - carry);
        if (n <= 0 || (size_t)n > sizeof data - carry) break;
        size_t end = carry + (size_t)n;
        size_t cursor = 0;
        while (cursor < end) {
            size_t offset = locate(end - cursor, data + cursor, needle, false);
            if (offset == end - cursor) break;
            ++count;
            cursor += offset + width;
        }
        if (end >= width - 1 && cursor < end - (width - 1)) cursor = end - (width - 1);
        carry = end - cursor;
        for (size_t i = 0; i < carry; ++i) data[i] = data[cursor + i];
    }
    close(fd);
    return count;
}

static struct field packages(enum mode theme) {
    bool opened = false;
    char text[64] = {0}, path[4096] = {0};
    if (theme == GENTOO) {
        size_t n = directory("/var/db/pkg", false, true, &opened);
        if (opened) {
            snprintf(text, sizeof text, "%zu (emerge)", n);
            return field_bytes(sizeof text, text);
        }
    }
    const char *__null_terminated active = "\"active\":true";
    size_t nix = manifest("/nix/var/nix/profiles/default/manifest.json", active) +
                 manifest("/run/current-system/sw/manifest.json", active);
    size_t flatpak = directory("/var/lib/flatpak/app", false, false, &opened);
    cstring source = getenv("HOME");
    char home[4001] = {0};
    if (source && strlen(source) < sizeof home) {
        snprintf(home, sizeof home, "%s", source);
        snprintf(path, sizeof path, "%s/.local/share/flatpak/app", home);
        flatpak += directory(path, false, false, &opened);
        snprintf(path, sizeof path, "%s/.nix-profile/manifest.json", home);
        size_t user = manifest(path, active);
        if (!user) {
            snprintf(path, sizeof path, "%s/.nix-profile/manifest.nix", home);
            user = manifest(path, "name = \"");
        }
        snprintf(path, sizeof path, "%s/.local/state/nix/profiles/home-manager/manifest.json", home);
        nix += user + manifest(path, active);
    }
    size_t counts[] = {
        directory("/var/lib/pacman/local", false, false, &opened),
        directory("/var/lib/dpkg/info", true, false, &opened),
        flatpak, directory("/var/lib/snapd/snaps", false, false, &opened), nix,
    };
    static const char *__null_terminated _Static const names[] = {"pacman", "dpkg", "flatpak", "snap", "nix"};
    struct field result = {0};
    for (size_t i = 0; i < sizeof counts / sizeof counts[0]; ++i) {
        if (!counts[i]) continue;
        if (result.len) append_string(&result, ", ");
        snprintf(text, sizeof text, "%zu (%s)", counts[i], names[i]);
        append(&result, strnlen(text, sizeof text), text);
    }
    return result.len ? result : field_string("Unknown");
}

static unsigned gpu_id(unsigned card, const char *__null_terminated key, bool *present) {
    char path[64] = {0}, data[15] = {0};
    snprintf(path, sizeof path, "/sys/class/drm/card%u/device/%s", card, key);
    size_t length = read_file(path, sizeof data, data);
    *present = length != 0;
    uint64_t id = number(length, data, 16);
    return id <= UINT16_MAX ? (unsigned)id : 0;
}

struct line_reader { char data[8192]; size_t next; size_t length; };
struct line { char data[4096]; size_t length; };

static bool next_line(int fd, struct line_reader *reader, struct line *line) {
    size_t size = 0;
    bool overflow = false;
    for (;;) {
        if (reader->next == reader->length) {
            ssize_t length = read(fd, reader->data, sizeof reader->data);
            if (length <= 0 || (size_t)length > sizeof reader->data) {
                line->length = overflow ? 0 : size;
                return line->length > 0;
            }
            reader->next = 0;
            reader->length = (size_t)length;
        }
        char byte = reader->data[reader->next++];
        if (byte == '\n') {
            line->length = overflow ? 0 : size;
            return true;
        }
        if (size < sizeof line->data) line->data[size++] = byte;
        else overflow = true;
    }
}

static struct field amd_model(unsigned device, unsigned revision) {
    struct field result = {0};
    int fd = open_root("/usr/share/libdrm/amdgpu.ids");
    if (fd < 0) return result;
    struct line_reader reader = {0};
    struct line line = {0};
    while (next_line(fd, &reader, &line)) {
        size_t n = line.length;
        if (n < 9 || line.data[4] != ',' || number(4, line.data, 16) != device) continue;
        size_t comma = 5;
        while (comma < n && line.data[comma] != ',') ++comma;
        if (comma < n && number(comma - 5, line.data + 5, 16) == revision) {
            result = trimmed(n - comma - 1, line.data + comma + 1);
            if (result.len) break;
        }
    }
    close(fd);
    return result;
}

static struct field gpu_model(unsigned vendor, unsigned device, unsigned subvendor,
                              unsigned subdevice, unsigned revision) {
    if (vendor == 0x1002) {
        struct field amd = amd_model(device, revision);
        if (amd.len) return amd;
    }
    const char *__null_terminated brand = vendor == 0x10de ? "NVIDIA" : vendor == 0x1002 ? "AMD" : "";
    int fd = open_root("/usr/share/hwdata/pci.ids");
    if (fd < 0) fd = open_root("/usr/share/misc/pci.ids");
    char text[64] = {0};
    if (fd < 0) {
        if (brand[0]) snprintf(text, sizeof text, "%s GPU 0x%04x", brand, device);
        else snprintf(text, sizeof text, "GPU 0x%04x:0x%04x", vendor, device);
        return field_bytes(sizeof text, text);
    }
    bool in_vendor = false, in_device = false;
    struct field model = {0};
    struct line_reader reader = {0};
    struct line line = {0};
    while (next_line(fd, &reader, &line)) {
        size_t n = line.length;
        if (!n || line.data[0] == '#' || line.data[0] == ' ') continue;
        if (line.data[0] != '\t') {
            if (in_vendor) break;
            in_vendor = n >= 5 && line.data[4] == ' ' && number(4, line.data, 16) == vendor;
        } else if (in_vendor && n >= 2) {
            if (line.data[1] != '\t') {
                if (in_device) break;
                in_device = n >= 6 && line.data[5] == ' ' && number(4, line.data + 1, 16) == device;
                if (in_device) model = trimmed(n - 6, line.data + 6);
            } else if (in_device && subvendor && subdevice && n >= 12 &&
                       line.data[6] == ' ' && line.data[11] == ' ' &&
                       number(4, line.data + 2, 16) == subvendor && number(4, line.data + 7, 16) == subdevice) {
                model = trimmed(n - 12, line.data + 12);
                break;
            }
        }
    }
    close(fd);
    if (!model.len) {
        if (!brand[0]) return field_string("Unknown GPU");
        snprintf(text, sizeof text, "%s GPU", brand);
        return field_bytes(sizeof text, text);
    }
    size_t start = locate(model.len, model.bytes, "[", false);
    size_t end = start < model.len ? locate(model.len - start - 1, model.bytes + start + 1, "]", false)
                                  : model.len;
    if (start < model.len && end < model.len - start - 1) ++start;
    else { start = 0; end = model.len; }
    struct field result = {0};
    if (brand[0] && (end == 0 || (model.bytes[start] != 'A' && model.bytes[start] != 'N'))) {
        append_string(&result, brand);
        append_string(&result, " ");
    }
    append(&result, end < 120 ? end : 120, model.bytes + start);
    return result;
}

static struct field gpu(void) {
    for (unsigned card = 0; card < 10; ++card) {
        bool present = false;
        unsigned vendor = gpu_id(card, "vendor", &present);
        if (!present) {
            char path[64] = {0}, data[65535] = {0};
            snprintf(path, sizeof path, "/sys/class/drm/card%u/device/uevent", card);
            size_t n = read_file(path, sizeof data, data);
            struct field name = value(n, data, "DRIVER=");
            if (name.len) {
                name.bytes[0] = (char)toupper((unsigned char)name.bytes[0]);
                return name;
            }
        } else if (vendor) {
            unsigned device = gpu_id(card, "device", &present);
            unsigned subvendor = gpu_id(card, "subsystem_vendor", &present);
            unsigned subdevice = gpu_id(card, "subsystem_device", &present);
            unsigned rev = gpu_id(card, "revision", &present);
            return gpu_model(vendor, device, subvendor, subdevice, rev);
        }
    }
    return field_string("Unknown GPU");
}

static int write_all(size_t length, const char *__counted_by(length) text) {
    size_t sent = 0;
    while (sent < length) {
        ssize_t n = write(STDOUT_FILENO, text + sent, length - sent);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0 || (size_t)n > length - sent) return 1;
        sent += (size_t)n;
    }
    return 0;
}

static int render(size_t length, const char *__counted_by(length) art,
                  const struct field *__counted_by(10) fields) {
    char output[OUTPUT_MAX] = {0};
    size_t used = 0, index = 0;
    for (size_t i = 0; i < length; ++i) {
        if (art[i]) {
            if (used == sizeof output) return 1;
            output[used++] = art[i];
        } else {
            if (index == 10) return 1;
            const struct field *item = &fields[index++];
            if (item->len > sizeof output - used) return 1;
            for (size_t j = 0; j < item->len; ++j) output[used++] = item->bytes[j];
        }
    }
    return index == 10 ? write_all(used, output) : 1;
}

int main(int argc, const char *__null_terminated _Static const *__counted_by(argc) argv) {
    enum mode mode = BEDROCK, detected = BEDROCK;
    bool forced = false;
    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "--bedrock") == 0) mode = BEDROCK;
        else if (strcmp(argv[i], "--gentoo") == 0) mode = GENTOO;
        else if (strcmp(argv[i], "--cachyos") == 0) mode = CACHYOS;
        else if (strcmp(argv[i], "--endeavouros") == 0) mode = ENDEAVOUROS;
        else if (strcmp(argv[i], "-v") == 0 || strcmp(argv[i], "--version") == 0) {
            const char version[] = "bfetch version 2.4.0-fastasf\n";
            return write_all(sizeof version - 1, version);
        } else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "--Help") == 0) {
            return printf("Usage: %s [OPTIONS]\nOptions:\n"
                          "  -v, --version    Show version\n  -h, --Help       Show this help\n"
                          "  --gentoo         Force Gentoo mode\n  --cachyos        Force CachyOS mode\n"
                          "  --endeavouros    Force EndeavourOS mode\n  --bedrock        Force Bedrock mode\n", argv[0]) < 0;
        } else {
            continue;
        }
        forced = true;
    }
    struct field os = distro(&detected);
    if (!forced) mode = detected;
    char data[255] = {0};
    size_t n = read_file("/proc/sys/kernel/osrelease", sizeof data, data);
    struct field desktop = field_string("Unknown");
    cstring wm = getenv("XDG_CURRENT_DESKTOP");
    if (wm) {
        desktop = field_string(wm);
    } else {
        cstring session = getenv("DESKTOP_SESSION");
        if (session) desktop = field_string(session);
    }
    const struct field fields[] = {
        os, n ? trimmed(n, data) : field_string("Unknown"), uptime(),
        desktop, packages(mode), terminal(), memory(), shell(), cpu(), gpu(),
    };
    switch (mode) {
        case GENTOO: return render(sizeof art_gentoo - 1, art_gentoo, fields);
        case CACHYOS: return render(sizeof art_cachyos - 1, art_cachyos, fields);
        case ENDEAVOUROS: return render(sizeof art_endeavouros - 1, art_endeavouros, fields);
        case BEDROCK: return render(sizeof art_bedrock - 1, art_bedrock, fields);
    }
    return 1;
}
