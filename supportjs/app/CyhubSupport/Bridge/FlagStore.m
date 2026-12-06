/* Cyhub Support -- Keychain-backed flag store (see FlagStore.h).
 *
 * This file provides the app's override of sj_host_get_flag(). The engine's
 * GetFlag binding (sj_engine.c) calls sj_host_get_flag() to obtain the flag;
 * the weak default there reads $FLAG (dev harness only). Here we read it from
 * the agent device's Keychain, so the flag is reachable ONLY by executing code
 * inside the app -- which is the whole point of the challenge.
 */
#import "FlagStore.h"
#import "sj_engine.h"

#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <string.h>

/* A generic-password item dedicated to the flag. */
static NSString *const kFlagService = @"com.cyhub.support.flag";
static NSString *const kFlagAccount = @"support-agent";

static NSMutableDictionary *flagQuery(void)
{
    NSMutableDictionary *q = [NSMutableDictionary dictionary];
    q[(__bridge id)kSecClass]       = (__bridge id)kSecClassGenericPassword;
    q[(__bridge id)kSecAttrService] = kFlagService;
    q[(__bridge id)kSecAttrAccount] = kFlagAccount;
    return q;
}

void FlagStoreProvision(const char *flag)
{
    if (!flag)
        return;
    NSData *data = [NSData dataWithBytes:flag length:strlen(flag)];

    /* Replace any previous value: delete then add (idempotent on relaunch). */
    SecItemDelete((__bridge CFDictionaryRef)flagQuery());

    NSMutableDictionary *add = flagQuery();
    add[(__bridge id)kSecValueData]       = data;
    add[(__bridge id)kSecAttrAccessible]  =
        (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus st = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    if (st != errSecSuccess)
        NSLog(@"[cyhub] FlagStoreProvision SecItemAdd failed: %d", (int)st);
}

int FlagStoreHasFlag(void)
{
    NSMutableDictionary *q = flagQuery();
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, NULL);
    return st == errSecSuccess ? 1 : 0;
}

/* Strong definition -- overrides the weak sj_host_get_flag in sj_engine.c at
 * link time. Returns a NUL-terminated C string owned by the host (the engine
 * never frees it), exactly as sj_engine.h specifies. */
const char *sj_host_get_flag(void)
{
    /* Host-owned storage; refreshed on each call from the Keychain. */
    static char buf[1024];
    buf[0] = '\0';

    NSMutableDictionary *q = flagQuery();
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;

    CFTypeRef out = NULL;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &out);
    if (st == errSecSuccess && out) {
        NSData *d = (__bridge_transfer NSData *)out;
        NSUInteger n = MIN(d.length, (NSUInteger)(sizeof(buf) - 1));
        memcpy(buf, d.bytes, n);
        buf[n] = '\0';
    }
    return buf;
}
