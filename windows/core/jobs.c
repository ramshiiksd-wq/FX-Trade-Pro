// Swift tasks on one thread: Host.swift calls this after each message from host.js; it runs every waiting task and returns when none is left.
#include <stdbool.h>
#define SWIFTCC __attribute__((swiftcall))
extern SWIFTCC void swift_task_donateThreadToGlobalExecutorUntil(bool (*stop)(void *), void *ctx);
static int calls;
static bool stop(void *x) { return ++calls > 100000; }
SWIFTCC int fx_run_jobs(void) { calls = 0; swift_task_donateThreadToGlobalExecutorUntil(stop, 0); return 0; }
