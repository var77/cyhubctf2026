/* Cyhub Support -- deterministic arena allocator for the interactive-message
 * QuickJS runtime.
 *
 * Each interactive message is evaluated in its own fresh JSRuntime backed by a
 * fresh arena (one mmap region, bump pointer + per-size-class LIFO free lists).
 * Because the arena starts empty every time and reuses freed blocks in a fixed
 * order, the heap layout a script produces is identical on the author's Mac,
 * in the Linux/arm64 dev harness, and on the deployed reader device -- it does
 * not depend on the host libc allocator's state. This is what makes the
 * interactive-message exploit reproducible rather than luck.
 */
#ifndef SJ_ARENA_H
#define SJ_ARENA_H

#include <stddef.h>
#include "quickjs.h"

/* Opaque arena handle. One per runtime. */
typedef struct SJArena SJArena;

/* Create / destroy the backing region. capacity is the usable byte budget. */
SJArena *sj_arena_new(size_t capacity);
void     sj_arena_free(SJArena *a);

/* The JSMallocFunctions vtable wired to the arena. The arena pointer is passed
 * as JS_NewRuntime2's opaque and recovered from JSMallocState::opaque. */
extern const JSMallocFunctions sj_arena_mf;

#endif /* SJ_ARENA_H */
