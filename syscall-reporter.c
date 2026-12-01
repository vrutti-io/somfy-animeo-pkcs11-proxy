/*
 * syscall reporting example for seccomp
 *
 * Copyright (c) 2012 The Chromium OS Authors <chromium-os-dev@chromium.org>
 * Authors:
 *  Will Drewry <wad@chromium.org>
 *  Kees Cook <keescook@chromium.org>
 *
 * The code may be used by anyone for any purpose, and can serve as a
 * starting point for developing applications using mode 2 seccomp.
 */
#include "config.h"
#if defined(SECCOMP) && defined(DEBUG_SECCOMP)
#include "syscall-reporter.h"
#include "syscall-names.h"

static void reporter(int nr, siginfo_t *info, void *context)
{
	if (!info || info->si_code != SYS_SECCOMP)
		return;
	unsigned int id = info->si_syscall;
	const char *name = "unknown";
	if (id < sizeof(syscall_names) / sizeof(syscall_names[0]) && syscall_names[id])
		name = syscall_names[id];
	size_t len = 0;
	while (name[len])
		++len;
	write(STDERR_FILENO, name, len);
	write(STDERR_FILENO, "\n", 1);
	_exit(1);
}

int install_syscall_reporter(void)
{
	struct sigaction act;
	sigset_t mask;
	memset(&act, 0, sizeof(act));
	sigemptyset(&mask);
	sigaddset(&mask, SIGSYS);

	act.sa_sigaction = &reporter;
	act.sa_flags = SA_SIGINFO;
	if (sigaction(SIGSYS, &act, NULL) < 0) {
		perror("sigaction");
		return -1;
	}
	if (sigprocmask(SIG_UNBLOCK, &mask, NULL)) {
		perror("sigprocmask");
		return -1;
	}
	return 0;
}
#endif
