/* Cyhub Support -- C/Objective-C prefix header.
 *
 * Applied (via GCC_PREFIX_HEADER) to every C/ObjC translation unit in the app
 * target, i.e. the QuickJS 2025-04-26 sources + sj_engine/sj_arena + FlagStore.
 * It is NOT applied to Swift.
 *
 * The engine Makefile builds QuickJS with -DCONFIG_VERSION=\"<VERSION>\" and
 * -D_GNU_SOURCE; quickjs.c concatenates CONFIG_VERSION as a string literal, so
 * it must be defined or the source does not compile. We reproduce those two
 * defines here so the app compiles the engine on the exact same terms as the
 * dev harness (quickjs/Makefile), keeping the heap layout identical.
 */
#ifndef SJ_PREFIX_H
#define SJ_PREFIX_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE 1
#endif

/* Must match quickjs/VERSION (2025-04-26). */
#ifndef CONFIG_VERSION
#define CONFIG_VERSION "2025-04-26"
#endif

#endif /* SJ_PREFIX_H */
