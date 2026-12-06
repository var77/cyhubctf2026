/* Cyhub Support -- Keychain-backed flag store.
 *
 * The flag lives ONLY in the reader (support-agent) device's Keychain. It is
 * reachable solely by executing code inside this app: the QuickJS engine's
 * GetFlag binding calls sj_host_get_flag(), which we override here to read the
 * Keychain entry (the weak default in sj_engine.c reads $FLAG and is for the
 * Linux/arm64 dev harness only).
 */
#ifndef FLAGSTORE_H
#define FLAGSTORE_H

#ifdef __cplusplus
extern "C" {
#endif

/* Store `flag` (a C string) into the Keychain, replacing any previous value.
 * Called once at agent-mode launch from the FLAG launch environment. */
void FlagStoreProvision(const char *flag);

/* Non-zero if a flag is currently provisioned in the Keychain. */
int FlagStoreHasFlag(void);

/* sj_host_get_flag() is defined in FlagStore.m and overrides the weak default
 * in sj_engine.c (declared in sj_engine.h). */

#ifdef __cplusplus
}
#endif

#endif /* FLAGSTORE_H */
