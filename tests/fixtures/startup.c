/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Measure short command launch/exit latency without a resident interpreter. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

struct command {
    const char *name;
    char *args[10];
};

static const struct command commands[] = {
    { "true", { "/usr/bin/true", NULL } },
    { "sh", { "/bin/sh", "-c", ":", NULL } },
    { "bash", { "/usr/bin/bash", "--noprofile", "--norc", "-c", ":", NULL } },
    { "ls", { "/usr/bin/ls", "-d", "/usr/bin", NULL } },
    { "gawk", { "/usr/bin/gawk", "BEGIN { exit }", NULL } },
    { "sed", { "/usr/bin/sed", "-n", "", "/dev/null", NULL } },
    { "nano", { "/usr/bin/nano", "--version", NULL } },
    { "vim", { "/usr/bin/vim", "-Nu", "NONE", "-i", "NONE", "-n", "-es", "-c", "qa!" } },
    { "vim-configured", { "/usr/bin/vim", "-Nu", "/etc/vimrc", "-i", "NONE", "-n", "-es", "-c", "qa!" } },
    { "python", { "/usr/bin/python3", "-I", "-c", "pass", NULL } },
    { "git", { "/usr/bin/git", "--version", NULL } },
    { "ninja", { "/usr/bin/ninja", "--version", NULL } },
    { "curl", { "/usr/bin/curl", "--version", NULL } },
    { "ssh", { "/usr/bin/ssh", "-V", NULL } },
    { "htop", { "/usr/bin/htop", "--version", NULL } },
};

static void fail(const char *what)
{
    perror(what);
    exit(1);
}

static uint64_t nanoseconds(void)
{
    struct timespec value;
    if (clock_gettime(CLOCK_MONOTONIC, &value))
        fail("clock_gettime");
    return (uint64_t)value.tv_sec * 1000000000 + value.tv_nsec;
}

static void drop_caches(void)
{
    int fd;
    sync();
    fd = open("/proc/sys/vm/drop_caches", O_WRONLY);
    if (fd < 0)
        fail("open drop_caches (run as root)");
    if (write(fd, "3\n", 2) != 2)
        fail("write drop_caches");
    if (close(fd))
        fail("close drop_caches");
}

static uint64_t launch(const struct command *command, int nullfd)
{
    uint64_t start = nanoseconds();
    pid_t pid = fork();
    int status;
    if (pid < 0)
        fail("fork");
    if (!pid) {
        for (int fd = 0; fd < 3; ++fd)
            if (dup2(nullfd, fd) < 0)
                _exit(126);
        execv(command->args[0], command->args);
        _exit(127);
    }
    while (waitpid(pid, &status, 0) < 0)
        if (errno != EINTR)
            fail("waitpid");
    uint64_t elapsed = nanoseconds() - start;
    if (!WIFEXITED(status) || WEXITSTATUS(status)) {
        fprintf(stderr, "%s failed: wait status=%d\n", command->name, status);
        exit(1);
    }
    return elapsed;
}

static int compare(const void *left, const void *right)
{
    uint64_t a = *(const uint64_t *)left, b = *(const uint64_t *)right;
    return (a > b) - (a < b);
}

int main(int argc, char **argv)
{
    uint64_t samples[101];
    char *end;
    int cold, nullfd;
    long count;
    if (argc != 3 || (strcmp(argv[1], "warm") && strcmp(argv[1], "cold"))) {
        fprintf(stderr, "Usage: %s warm|cold SAMPLES (1..101)\n", argv[0]);
        return 2;
    }
    count = strtol(argv[2], &end, 10);
    if (*end || count < 1 || count > 101)
        return 2;
    cold = !strcmp(argv[1], "cold");
    /* Compare the same locale even when an image changes its console default. */
    if (setenv("LC_ALL", "C", 1) || setenv("LANG", "C", 1))
        fail("setenv locale");
    nullfd = open("/dev/null", O_RDWR | O_CLOEXEC);
    if (nullfd < 0)
        fail("/dev/null");
    puts("STARTUP_ENV,LC_ALL=C,LANG=C");
    puts("STARTUP,application,cache,samples,median_us,p90_us,min_us,max_us");
    for (size_t i = 0; i < sizeof(commands) / sizeof(commands[0]); ++i) {
        if (access(commands[i].args[0], X_OK)) {
            fprintf(stderr, "Missing benchmark command: %s\n", commands[i].args[0]);
            return 1;
        }
        /* Isolate applications: retain this command's warmed pages, rather
         * than the accumulated footprint of every preceding executable.
         * Cache maintenance and the warmup are outside the timed interval.
         */
        if (!cold) {
            drop_caches();
            (void)launch(&commands[i], nullfd);
        }
        for (long j = 0; j < count; ++j) {
            if (cold)
                drop_caches();
            samples[j] = launch(&commands[i], nullfd);
        }
        qsort(samples, count, sizeof(samples[0]), compare);
        printf("STARTUP,%s,%s,%ld,%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 "\n",
               commands[i].name, argv[1], count, samples[count / 2] / 1000,
               samples[(count * 9 + 9) / 10 - 1] / 1000,
               samples[0] / 1000, samples[count - 1] / 1000);
        fflush(stdout);
    }
    if (close(nullfd))
        fail("close /dev/null");
    return 0;
}
