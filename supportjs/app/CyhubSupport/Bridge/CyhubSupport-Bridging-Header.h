/* Cyhub Support -- Swift/Objective-C bridging header.
 *
 * Exposes the C/ObjC surface the Swift app calls:
 *   - sj_eval_interactive()  : run an interactive-message script in QuickJS
 *   - sj_host_get_flag()     : (overridden in FlagStore.m) Keychain flag reader
 *   - FlagStoreProvision()   : store the flag into the Keychain at launch
 *
 * GetFlag itself is deliberately NOT declared here: there is no legitimate code
 * path to it. It stays in the binary (sj_engine.c, __attribute__((used))) only
 * so the interactive-message exploit can hijack a C-function object to reach it.
 */
#import "sj_engine.h"
#import "FlagStore.h"
