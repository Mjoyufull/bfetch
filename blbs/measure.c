#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

static void snapshot(pid_t child, const char *phase, const char *file) {
    char path[80], line[256];
    int size = snprintf(path, sizeof path, "/proc/%ld/%s", (long)child, file);
    if (size <= 0 || (size_t)size >= sizeof path) return;
    FILE *input = fopen(path, "r");
    if (!input) return;
    while (fgets(line, sizeof line, input)) {
        char key[40];
        unsigned long value;
        if (sscanf(line, "%39[^:]: %lu kB", key, &value) != 2) continue;
        if (!strcmp(key, "Rss") || !strcmp(key, "Pss") ||
            !strcmp(key, "Private_Dirty") || !strcmp(key, "Private_Clean") ||
            !strcmp(key, "VmSize") || !strcmp(key, "VmHWM") || !strcmp(key, "VmStk"))
            printf("%s_%s_kib=%lu\n", phase, key, value);
    }
    fclose(input);
}

int main(int argc, char **argv) {
    bool trace = argc > 1 && !strcmp(argv[1], "--trace");
    int index = trace ? 2 : 1;
    if (argc <= index) return 2;

    pid_t child = fork();
    if (child < 0) return 2;
    if (child == 0) {
        int null = open("/dev/null", O_WRONLY);
        if (null < 0 || dup2(null, STDOUT_FILENO) < 0) _exit(125);
        if (null != STDOUT_FILENO) close(null);
        if (trace) {
            if (ptrace(PTRACE_TRACEME, 0, NULL, NULL) < 0) _exit(125);
            raise(SIGSTOP);
        }
        execv(argv[index], &argv[index]);
        _exit(errno == ENOENT ? 127 : 126);
    }

    int status;
    struct rusage usage;
    if (trace) {
        if (waitpid(child, &status, 0) < 0 || !WIFSTOPPED(status)) return 2;
        if (ptrace(PTRACE_SETOPTIONS, child, NULL,
                   PTRACE_O_TRACEEXEC | PTRACE_O_TRACEEXIT | PTRACE_O_EXITKILL) < 0) {
            (void)kill(child, SIGKILL);
            (void)waitpid(child, NULL, 0);
            return 2;
        }
        int signal = 0;
        for (;;) {
            if (ptrace(PTRACE_CONT, child, NULL, signal) < 0 ||
                wait4(child, &status, 0, &usage) < 0) return 2;
            if (!WIFSTOPPED(status)) break;
            const char *phase = status >> 16 == PTRACE_EVENT_EXEC ? "exec" :
                                status >> 16 == PTRACE_EVENT_EXIT ? "exit" : NULL;
            if (phase) {
                snapshot(child, phase, "smaps_rollup");
                snapshot(child, phase, "status");
            }
            signal = phase ? 0 : WSTOPSIG(status);
        }
    } else {
        if (wait4(child, &status, 0, &usage) < 0) return 2;
    }
    printf("user_s=%ld.%06ld\nsystem_s=%ld.%06ld\n", (long)usage.ru_utime.tv_sec,
           (long)usage.ru_utime.tv_usec, (long)usage.ru_stime.tv_sec, (long)usage.ru_stime.tv_usec);
    printf("max_rss_kib=%ld\nminor_faults=%ld\nmajor_faults=%ld\n"
           "voluntary_switches=%ld\ninvoluntary_switches=%ld\n",
           usage.ru_maxrss, usage.ru_minflt, usage.ru_majflt, usage.ru_nvcsw, usage.ru_nivcsw);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
