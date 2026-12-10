/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Run on both native-WP 486 and software-WP 386, with and without an x87. */
#define _GNU_SOURCE
#include <errno.h>
#include <elf.h>
#include <fenv.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ptrace.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <ucontext.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "line %d: %s (errno=%d)\n", __LINE__, #expr, errno); \
    exit(1); \
} } while (0)

static volatile sig_atomic_t signal_ok;
static const char *executable;

static void signal_handler(int sig, siginfo_t *info, void *context)
{
    ucontext_t *uc = context;
    (void)sig;
    (void)info;
    signal_ok = 0;
    if (uc->uc_mcontext.fpregs &&
        (uc->uc_mcontext.fpregs->cw & 0xc00) == FE_UPWARD)
        signal_ok |= 1;
    if (fegetround() == FE_TONEAREST)
        signal_ok |= 2;
    if (!fesetround(FE_DOWNWARD))
        signal_ok |= 4;
}

static void wait_success(pid_t child)
{
    int status;
    CHECK(child > 0);
    CHECK(waitpid(child, &status, 0) == child);
    CHECK(WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static void check_usercopy(void)
{
    size_t page = sysconf(_SC_PAGESIZE);
    unsigned char *p = mmap(NULL, 2 * page, PROT_READ | PROT_WRITE,
                            MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    int pipefd[2];
    const char data[] = "0123456789abcdef";
    int zero;
    pid_t child;

    CHECK(p != MAP_FAILED);
    memset(p, 0x33, 2 * page);
    CHECK(pipe(pipefd) == 0);
    CHECK(write(pipefd[1], data, 16) == 16);
    child = fork();
    CHECK(child >= 0);
    if (!child) {
        /* read() must fault in a private page instead of changing the parent. */
        CHECK(read(pipefd[0], p, 16) == 16);
        CHECK(memcmp(p, data, 16) == 0);
        _exit(0);
    }
    wait_success(child);
    for (size_t i = 0; i < 16; ++i)
        CHECK(p[i] == 0x33);

    CHECK(mprotect(p, 2 * page, PROT_READ) == 0);
    CHECK(write(pipefd[1], data, 16) == 16);
    errno = 0;
    CHECK(read(pipefd[0], p, 16) == -1 && errno == EFAULT);
    CHECK(p[0] == 0x33);
    CHECK(mprotect(p, page, PROT_READ | PROT_WRITE) == 0);
    CHECK(read(pipefd[0], p, 16) == 16);

    /* /dev/zero exercises clear_user and its unwritten suffix at a boundary. */
    zero = open("/dev/zero", O_RDONLY);
    CHECK(zero >= 0);
    CHECK(read(zero, p + page - 8, 16) == 8);
    for (size_t i = page - 8; i < page; ++i)
        CHECK(p[i] == 0);
    CHECK(p[page] == 0x33);
    CHECK(close(zero) == 0);
    CHECK(close(pipefd[0]) == 0 && close(pipefd[1]) == 0);
    CHECK(munmap(p, 2 * page) == 0);
}

static void check_cas(int required)
{
    const int operation = 0x38600001;
    size_t page = sysconf(_SC_PAGESIZE);
    uint32_t *p = mmap(NULL, page, PROT_READ | PROT_WRITE,
                       MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    uint32_t args[4];
    long result;

    CHECK(p != MAP_FAILED);
    *p = 386;
    args[0] = (uintptr_t)p;
    args[1] = 386;
    args[2] = 486;
    result = syscall(SYS_arch_prctl, operation, args);
    if (!required && result == -1 && (errno == EINVAL || errno == ENOSYS)) {
        puts("386 CAS unavailable on build-host kernel; guest check required");
    } else {
        CHECK(result == 0 && args[3] == 386 && *p == 486);
        CHECK(syscall(SYS_arch_prctl, operation, args) == 0);
        CHECK(args[3] == 486 && *p == 486);
        CHECK(mprotect(p, page, PROT_READ) == 0);
        args[1] = 486;
        args[2] = 586;
        CHECK(syscall(SYS_arch_prctl, operation, args) == -1 && errno == EFAULT);
        CHECK(*p == 486);
        args[0]++;
        CHECK(syscall(SYS_arch_prctl, operation, args) == -1 && errno == EFAULT);
    }
    CHECK(munmap(p, page) == 0);
}

static void *thread_rounding(void *unused)
{
    (void)unused;
    CHECK(fegetround() == FE_UPWARD);
    CHECK(fesetround(FE_DOWNWARD) == 0);
    return NULL;
}

static void check_x87(void)
{
    struct sigaction action = { .sa_sigaction = signal_handler,
                                .sa_flags = SA_SIGINFO };
    const double input = 2.25;
    pthread_t thread;
    pid_t child;

    CHECK(sigemptyset(&action.sa_mask) == 0);
    CHECK(sigaction(SIGUSR1, &action, NULL) == 0);
    CHECK(fesetround(FE_UPWARD) == 0);
    for (int i = 0; i < 8; ++i) {
        double output;
        long number = SYS_kill;
        /* Keep a live x87 stack value across actual signal delivery. */
        asm volatile("fldl %2; int $0x80; fstpl %0"
                     : "=m"(output), "+a"(number)
                     : "m"(input), "b"(getpid()), "c"(SIGUSR1)
                     : "memory", "cc", "st");
        if (number || signal_ok != 7 || output != input)
            fprintf(stderr, "signal return=%ld checks=%d rounding=%d value=%a expected=%a\n",
                    number, signal_ok, fegetround(), output, input);
        CHECK(number == 0 && signal_ok == 7 && output == input);
        CHECK(fegetround() == FE_UPWARD);
    }
    CHECK(pthread_create(&thread, NULL, thread_rounding, NULL) == 0);
    CHECK(pthread_join(thread, NULL) == 0);
    CHECK(fegetround() == FE_UPWARD);
    child = fork();
    CHECK(child >= 0);
    if (!child) {
        CHECK(fegetround() == FE_UPWARD);
        execl(executable, executable, "--exec-state", (char *)NULL);
        _exit(1);
    }
    wait_success(child);
    CHECK(fesetround(FE_TONEAREST) == 0);
}

static void check_x87_regset(void)
{
    pid_t child = fork();
    int status;
    struct user_fpregs_struct regs;
    struct iovec iov = { .iov_base = &regs, .iov_len = sizeof(regs) };
    const long double top = 6.5L, next = 3.25L;

    CHECK(child >= 0);
    if (!child) {
        const double first = 1.25, second = 2.5;
        double result_top, result_next;
        long number = SYS_kill;
        CHECK(ptrace(PTRACE_TRACEME, 0, NULL, NULL) == 0);
        /* TOP=6 makes the regset copy split across the physical array end. */
        asm volatile("fldl %3; fldl %4; int $0x80; fstpl %0; fstpl %1"
                     : "=m"(result_top), "=m"(result_next), "+a"(number)
                     : "m"(first), "m"(second), "b"(getpid()), "c"(SIGSTOP)
                     : "memory", "cc", "st", "st(1)");
        CHECK(number == 0 && result_top == 6.5 && result_next == 3.25);
        _exit(0);
    }
    CHECK(waitpid(child, &status, 0) == child);
    CHECK(WIFSTOPPED(status) && WSTOPSIG(status) == SIGSTOP);
    CHECK(ptrace(PTRACE_GETREGSET, child, (void *)(uintptr_t)NT_PRFPREG, &iov) == 0);
    CHECK(iov.iov_len == sizeof(regs));
    memcpy((char *)regs.st_space, &top, 10);
    memcpy((char *)regs.st_space + 10, &next, 10);
    CHECK(ptrace(PTRACE_SETREGSET, child, (void *)(uintptr_t)NT_PRFPREG, &iov) == 0);
    CHECK(ptrace(PTRACE_CONT, child, NULL, NULL) == 0);
    wait_success(child);
}

static void divide_signal(int sig, siginfo_t *info, void *context)
{
    (void)context;
    if (sig == SIGFPE && info->si_code == FPE_FLTDIV && info->si_addr)
        _exit(0);
    static const char message[] = "x87 divide exception has incorrect siginfo\n";
    (void)write(STDERR_FILENO, message, sizeof(message) - 1);
    _exit(3);
}

static void check_x87_exception(void)
{
    pid_t child = fork();
    CHECK(child >= 0);
    if (!child) {
        struct sigaction action = { .sa_sigaction = divide_signal,
                                    .sa_flags = SA_SIGINFO };
        volatile double one = 1.0, zero = 0.0, result;
        CHECK(sigemptyset(&action.sa_mask) == 0);
        CHECK(sigaction(SIGFPE, &action, NULL) == 0);
        CHECK(feenableexcept(FE_DIVBYZERO) != -1);
        result = one / zero;
        asm volatile("fwait");
        (void)result;
        _exit(2);
    }
    wait_success(child);
}

int main(int argc, char **argv)
{
    executable = argv[0];
    if (argc == 2 && !strcmp(argv[1], "--exec-state"))
        return fegetround() != FE_TONEAREST;
    check_usercopy();
    check_cas(argc == 2 && !strcmp(argv[1], "--require-cas"));
    check_x87();
    check_x87_regset();
    check_x87_exception();
    puts("Legacy CPU checks passed: COW, permissions, partial copies, CAS, x87 signals, exceptions, regsets, clone and exec");
    return 0;
}
