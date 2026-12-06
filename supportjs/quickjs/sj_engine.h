/* Cyhub Support -- interactive-message script engine.
 *
 * The chat client renders "interactive messages" (e.g. the animate-text
 * template) by handing their embedded script to this engine, which runs it in
 * a sandboxed QuickJS runtime and returns the script's completion value as a
 * string. Each call gets a brand-new runtime on a fresh deterministic arena
 * (see sj_arena.h), a memory cap, and a wall-clock interrupt so a hostile or
 * runaway message cannot exhaust or hang the reader.
 *
 * This engine is QuickJS 2025-04-26. That release carries CVE-2025-62494.
 */
#ifndef SJ_ENGINE_H
#define SJ_ENGINE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Evaluate an interactive-message script.
 *
 *   src     NUL-terminated script source (one interactive message's code)
 *   outbuf  caller buffer that receives the completion value as a C string
 *   outcap  size of outbuf
 *
 * Returns 0 on normal completion, non-zero if the script threw or was
 * interrupted (outbuf then holds the error text, truncated to fit). outbuf is
 * always NUL-terminated when outcap > 0.
 */
int sj_eval_interactive(const char *src, char *outbuf, size_t outcap);

/* Host-provided flag source. The engine never stores the flag itself; GetFlag
 * calls this. The default (weak) implementation reads the FLAG environment
 * variable, which is what the Linux/arm64 dev harness uses. The iOS client
 * overrides it to read the support agent's Keychain entry. Returns a
 * NUL-terminated string owned by the host (not freed by the engine), or NULL.
 */
const char *sj_host_get_flag(void);

#ifdef __cplusplus
}
#endif

#endif /* SJ_ENGINE_H */
