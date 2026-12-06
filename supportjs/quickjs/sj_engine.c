/* Interactive-message script engine -- see sj_engine.h. */
#include "sj_engine.h"
#include "sj_arena.h"
#include "quickjs.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>

/* Resource caps for one interactive message. */
#define SJ_ARENA_BYTES   (24u * 1024 * 1024)   /* arena capacity         */
#define SJ_MEM_LIMIT     (16u * 1024 * 1024)   /* QuickJS accounting cap */
#define SJ_STACK_BYTES   (1u * 1024 * 1024)    /* JS stack cap           */
#define SJ_TIME_BUDGET_MS 2000                 /* wall-clock per message */

/* ------------------------------------------------------------------ */
/* GetFlag: the privileged native binding.
 *
 * This has the exact JSCFunction ABI -- (ctx, this_val, argc, argv) -- so that
 * an attacker who achieves an arbitrary native call inside the QuickJS process
 * (via CVE-2025-62494) can redirect a C-function object's pointer here and
 * invoke it with a well-formed QuickJS calling convention, getting the flag
 * back as a proper JS string.
 *
 * It is compiled into every build but DELIBERATELY NOT registered on the global
 * object or any reachable prototype: there is no legitimate JS path to it. It
 * is marked `used` + default visibility so release LTO/strip keeps it and its
 * symbol stays resolvable for the intended hijack.
 */
__attribute__((used, visibility("default")))
JSValue GetFlag(JSContext *ctx, JSValueConst this_val,
                int argc, JSValueConst *argv)
{
    (void)this_val; (void)argc; (void)argv;
    const char *flag = sj_host_get_flag();
    if (!flag)
        return JS_NewString(ctx, "");
    return JS_NewString(ctx, flag);
}

/* Default host flag source: the FLAG env var. Weak so the iOS client can
 * override with a Keychain-backed implementation at link time. */
__attribute__((weak))
const char *sj_host_get_flag(void)
{
    return getenv("FLAG");
}

/* ------------------------------------------------------------------ */
/* Wall-clock interrupt: stop a message that runs too long. */
typedef struct {
    struct timespec start;
    long budget_ms;
} SJDeadline;

static long sj_elapsed_ms(const struct timespec *start)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (now.tv_sec - start->tv_sec) * 1000L +
           (now.tv_nsec - start->tv_nsec) / 1000000L;
}

static int sj_interrupt(JSRuntime *rt, void *opaque)
{
    (void)rt;
    SJDeadline *d = (SJDeadline *)opaque;
    return sj_elapsed_ms(&d->start) > d->budget_ms;
}

/* ------------------------------------------------------------------ */
/* DEBUG-ONLY exploit-dev helpers. Compiled only when SJ_DEBUG_HELPERS is
 * defined (dev harness). They are NEVER present in the shipped app build, so
 * the reference exploit must not use them -- they exist purely to validate the
 * post-primitive machinery (forge + call) in isolation from the ASLR leak. */
#ifdef SJ_DEBUG_HELPERS
static JSValue dbg_addrof(JSContext *ctx, JSValueConst this_val,
                          int argc, JSValueConst *argv)
{
    return JS_NewBigUint64(ctx, (uint64_t)(uintptr_t)JS_VALUE_GET_PTR(argv[0]));
}
static JSValue dbg_read(JSContext *ctx, JSValueConst this_val,
                        int argc, JSValueConst *argv)
{
    uint64_t addr = 0, len = 0;
    JS_ToBigInt64(ctx, (int64_t *)&addr, argv[0]);
    JS_ToIndex(ctx, &len, argv[1]);
    /* Raw bytes as an ArrayBuffer -- NOT a string, which would UTF-8 decode. */
    return JS_NewArrayBufferCopy(ctx, (const uint8_t *)(uintptr_t)addr, (size_t)len);
}
static JSValue dbg_write(JSContext *ctx, JSValueConst this_val,
                         int argc, JSValueConst *argv)
{
    uint64_t addr = 0; size_t len = 0;
    JS_ToBigInt64(ctx, (int64_t *)&addr, argv[0]);
    /* argv[1] is an ArrayBuffer of raw bytes (strings would UTF-8 encode). */
    uint8_t *buf = JS_GetArrayBuffer(ctx, &len, argv[1]);
    if (buf) memcpy((void *)(uintptr_t)addr, buf, len);
    return JS_UNDEFINED;
}
static void sj_register_debug(JSContext *ctx)
{
    JSValue g = JS_GetGlobalObject(ctx);
    JS_SetPropertyStr(ctx, g, "addrof", JS_NewCFunction(ctx, dbg_addrof, "addrof", 1));
    JS_SetPropertyStr(ctx, g, "dbg_read", JS_NewCFunction(ctx, dbg_read, "dbg_read", 2));
    JS_SetPropertyStr(ctx, g, "dbg_write", JS_NewCFunction(ctx, dbg_write, "dbg_write", 2));
    JS_FreeValue(ctx, g);
}
#endif

/* ------------------------------------------------------------------ */
static void sj_copy_out(JSContext *ctx, JSValueConst v, char *outbuf, size_t outcap)
{
    if (outcap == 0)
        return;
    size_t len = 0;
    const char *s = JS_ToCStringLen(ctx, &len, v);
    if (!s) {
        outbuf[0] = '\0';
        return;
    }
    if (len >= outcap)
        len = outcap - 1;
    memcpy(outbuf, s, len);
    outbuf[len] = '\0';
    JS_FreeCString(ctx, s);
}

int sj_eval_interactive(const char *src, char *outbuf, size_t outcap)
{
    int rc = 0;
    if (outcap)
        outbuf[0] = '\0';

    SJArena *arena = sj_arena_new(SJ_ARENA_BYTES);
    if (!arena) {
        if (outcap)
            snprintf(outbuf, outcap, "engine: out of memory");
        return -1;
    }

    JSRuntime *rt = JS_NewRuntime2(&sj_arena_mf, arena);
    if (!rt) {
        sj_arena_free(arena);
        if (outcap)
            snprintf(outbuf, outcap, "engine: runtime init failed");
        return -1;
    }

    JS_SetMemoryLimit(rt, SJ_MEM_LIMIT);
    JS_SetMaxStackSize(rt, SJ_STACK_BYTES);

    SJDeadline deadline;
    clock_gettime(CLOCK_MONOTONIC, &deadline.start);
    deadline.budget_ms = SJ_TIME_BUDGET_MS;
    JS_SetInterruptHandler(rt, sj_interrupt, &deadline);

    /* Standard intrinsics only. quickjs-libc (std/os: file + process access)
     * is intentionally NOT linked, so no filesystem or exec surface exists. */
    JSContext *ctx = JS_NewContext(rt);
    if (!ctx) {
        JS_FreeRuntime(rt);
        sj_arena_free(arena);
        if (outcap)
            snprintf(outbuf, outcap, "engine: context init failed");
        return -1;
    }

#ifdef SJ_DEBUG_HELPERS
    sj_register_debug(ctx);
#endif

    JSValue res = JS_Eval(ctx, src, strlen(src), "<interactive>",
                          JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(res)) {
        JSValue exc = JS_GetException(ctx);
        sj_copy_out(ctx, exc, outbuf, outcap);
        JS_FreeValue(ctx, exc);
        rc = 1;
    } else {
        sj_copy_out(ctx, res, outbuf, outcap);
    }
    JS_FreeValue(ctx, res);

    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    sj_arena_free(arena);
    return rc;
}
