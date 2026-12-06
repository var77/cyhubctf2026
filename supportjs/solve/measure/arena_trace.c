/* MEASUREMENT COPY of quickjs/sj_arena.c with an allocation trace (gated on
 * $SJ_TRACE). Used ONLY by solve/measure to read the app's (no-debug-helper)
 * heap layout so exploit_app.js can be re-baked. The original engine arena in
 * quickjs/ is unchanged. Keep in sync if sj_arena.c ever changes. */
#include <stdio.h>
static int sj_trace_n = 0;
#define SJ_TRACE_ON (getenv("SJ_TRACE") != NULL)
#include "sj_arena.h"

#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/mman.h>

/* 16-byte alignment for every returned pointer (matches system malloc on
 * arm64/x86-64, so object layout assumptions carry over). */
#define SJ_ALIGN      16
#define SJ_HDR        16            /* header kept immediately before the user
                                     * pointer; 16 so user data stays aligned */
#define SJ_NCLASS     1024          /* size classes: 16,32,...,16*1024 bytes */
#define SJ_CLASS_STEP 16

/* Interactive messages are evaluated one at a time, each in a fresh runtime on
 * a fresh arena. We map that arena at a FIXED base so the heap layout a given
 * message produces is not merely self-consistent but address-stable across
 * runs and devices -- the property that makes an interactive message render
 * identically everywhere. (It also means heap addresses are deterministic
 * rather than randomized.) If the fixed mapping is unavailable the allocator
 * falls back to a kernel-chosen address. */
#define SJ_FIXED_BASE ((void *)0x0000120000000000ULL)

/* Block header. For a live block only `size` matters. For a freed block the
 * user area's first 8 bytes hold the free-list `next`. */
typedef struct SJHdr {
    size_t size;                    /* usable bytes (rounded, excludes header) */
    size_t _pad;                    /* keep header 16 bytes */
} SJHdr;

struct SJArena {
    uint8_t *base;                  /* mmap region start */
    uint8_t *cur;                   /* bump pointer */
    uint8_t *end;                   /* region end */
    size_t   map_len;               /* bytes mmap'd (for munmap) */
    void    *freelist[SJ_NCLASS];   /* LIFO free lists, indexed by class-1 */
    void    *big_free;              /* oversized freed blocks (exact-fit LIFO) */
};

static size_t sj_round(size_t n)
{
    if (n == 0) n = 1;
    return (n + (SJ_ALIGN - 1)) & ~(size_t)(SJ_ALIGN - 1);
}

static int sj_class_of(size_t rounded)
{
    size_t idx = rounded / SJ_CLASS_STEP;      /* 1-based */
    if (idx >= 1 && idx <= SJ_NCLASS)
        return (int)(idx - 1);
    return -1;                                  /* oversized */
}

SJArena *sj_arena_new(size_t capacity)
{
    SJArena *a = (SJArena *)calloc(1, sizeof(*a));
    if (!a)
        return NULL;
    /* Round the region up to a page and add slack for headers. */
    size_t len = capacity + (1u << 20);
    long pg = 4096;
    len = (len + pg - 1) & ~(size_t)(pg - 1);
    void *m = mmap(SJ_FIXED_BASE, len, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0);
    if (m == MAP_FAILED) {
        /* Fall back to a kernel-chosen address if the fixed slot is taken. */
        m = mmap(NULL, len, PROT_READ | PROT_WRITE,
                 MAP_PRIVATE | MAP_ANON, -1, 0);
    }
    if (m == MAP_FAILED) {
        free(a);
        return NULL;
    }
    a->base = (uint8_t *)m;
    a->cur  = a->base;
    a->end  = a->base + len;
    a->map_len = len;
    return a;
}

void sj_arena_free(SJArena *a)
{
    if (!a)
        return;
    if (a->base)
        munmap(a->base, a->map_len);
    free(a);
}

/* Recover the arena from the malloc state QuickJS hands each callback. */
static SJArena *arena_of(JSMallocState *s)
{
    return (SJArena *)s->opaque;
}

static void *sj_hdr_to_user(SJHdr *h) { return (uint8_t *)h + SJ_HDR; }
static SJHdr *sj_user_to_hdr(void *p) { return (SJHdr *)((uint8_t *)p - SJ_HDR); }

static void *sj_bump(SJArena *a, size_t rounded)
{
    /* header + user data, both aligned */
    uint8_t *h = a->cur;
    uint8_t *next = h + SJ_HDR + rounded;
    if (next > a->end)
        return NULL;                /* arena exhausted */
    a->cur = next;
    SJHdr *hdr = (SJHdr *)h;
    hdr->size = rounded;
    hdr->_pad = 0;
    return sj_hdr_to_user(hdr);
}

static void *sj_alloc(SJArena *a, size_t size)
{
    size_t rounded = sj_round(size);
    int cls = sj_class_of(rounded);
    if (cls >= 0) {
        void *p = a->freelist[cls];
        if (p) {                    /* LIFO reuse: deterministic */
            a->freelist[cls] = *(void **)p;
            return p;
        }
    } else {
        /* oversized: walk the exact-fit list */
        void **pp = &a->big_free;
        while (*pp) {
            void *blk = *pp;
            if (sj_user_to_hdr(blk)->size == rounded) {
                *pp = *(void **)blk;
                return blk;
            }
            pp = (void **)blk;
        }
    }
    return sj_bump(a, rounded);
}

static void sj_release(SJArena *a, void *p)
{
    SJHdr *hdr = sj_user_to_hdr(p);
    int cls = sj_class_of(hdr->size);
    if (cls >= 0) {
        *(void **)p = a->freelist[cls];
        a->freelist[cls] = p;
    } else {
        *(void **)p = a->big_free;
        a->big_free = p;
    }
}

/* ---- JSMallocFunctions vtable ---- */

static void *sj_js_malloc(JSMallocState *s, size_t size)
{
    if (s->malloc_size + size > s->malloc_limit)
        return NULL;
    void *p = sj_alloc(arena_of(s), size);
    if (SJ_TRACE_ON) fprintf(stderr, "[trace %4d] malloc  size=%-8zu -> %p\n", sj_trace_n++, size, p);
    return p;
}

static void sj_js_free(JSMallocState *s, void *ptr)
{
    if (!ptr)
        return;
    sj_release(arena_of(s), ptr);
}

static void *sj_js_realloc(JSMallocState *s, void *ptr, size_t size)
{
    if (!ptr)
        return size ? sj_alloc(arena_of(s), size) : NULL;
    if (size == 0) {
        sj_release(arena_of(s), ptr);
        return NULL;
    }
    SJHdr *hdr = sj_user_to_hdr(ptr);
    size_t old = hdr->size;
    size_t rounded = sj_round(size);
    if (rounded <= old)
        return ptr;                 /* shrink in place */
    if (s->malloc_size + size - old > s->malloc_limit)
        return NULL;
    void *np = sj_alloc(arena_of(s), size);
    if (!np)
        return NULL;
    memcpy(np, ptr, old);
    sj_release(arena_of(s), ptr);
    if (SJ_TRACE_ON) fprintf(stderr, "[trace %4d] realloc size=%-8zu -> %p (was %p)\n", sj_trace_n++, size, np, ptr);
    return np;
}

static size_t sj_js_usable_size(const void *ptr)
{
    if (!ptr)
        return 0;
    return sj_user_to_hdr((void *)ptr)->size;
}

const JSMallocFunctions sj_arena_mf = {
    sj_js_malloc,
    sj_js_free,
    sj_js_realloc,
    sj_js_usable_size,
};
