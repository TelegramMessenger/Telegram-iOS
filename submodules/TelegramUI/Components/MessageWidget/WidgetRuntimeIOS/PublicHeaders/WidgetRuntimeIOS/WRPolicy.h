#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// widget-sandbox's SDK policy (`third-party/widget-sandbox/gesture/twidget/sdk_policy.h`), for the app to check what a
/// runtime extension says a widget asked for (M5 of the Enhanced Security extension plan): the same checks the runtime
/// runs on the widget's own arguments, run a second time on the reply. Every method takes untrusted values.
@interface WRPolicy : NSObject
- (instancetype)init NS_UNAVAILABLE;
/// `checkLink`: the normalised URL, or nil. `telegram`: openTelegramLink (t.me, telegram.me, telegram.dog and their
/// subdomains only); else openLink (every other host).
+ (nullable NSString *)checkLink:(NSString *)url telegram:(BOOL)telegram;
/// `checkRequestData`: 1–64 bytes of well-formed UTF-8.
+ (BOOL)checkRequestData:(NSData *)data;
/// `checkCopyText`: 1–256 UTF-16 code units, well-formed.
+ (BOOL)checkCopyText:(NSString *)text;
/// `checkWalletTransaction` on a `sendTransaction` call's JSON: the checked transaction's JSON, or nil.
+ (nullable NSString *)checkWalletTransactionJSON:(NSString *)json;
/// `checkSignDataPayload` on a `signData` call's JSON: the checked payload's JSON, or nil.
+ (nullable NSString *)checkSignDataJSON:(NSString *)json;
/// `checkHaptic` on a haptic's kind and its style or type.
+ (BOOL)checkHapticKind:(NSString *)kind value:(nullable NSString *)value;
/// `checkStorageCommit` on one area's whole content ([key, value] pairs): its name `local` or `session`, its values
/// strings, its keys and values within the 4 KB quota (a key given twice counts once: the caller refuses repeats).
+ (BOOL)checkStorageArea:(NSString *)area entries:(NSArray<NSArray<NSString *> *> *)entries;
@end

NS_ASSUME_NONNULL_END
