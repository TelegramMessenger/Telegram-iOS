#import <Foundation/Foundation.h>

/// Resolves one shared storage location for the app and all its extensions.
@interface AyuGramAppGroup : NSObject
+ (NSString * _Nonnull)identifierForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(identifier(baseAppBundleId:));
+ (NSURL * _Nullable)containerURLForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(containerURL(baseAppBundleId:));
+ (NSString * _Nullable)keychainScopeForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(keychainScope(baseAppBundleId:));
+ (NSString * _Nonnull)privateKeychainBundleIdForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(privateKeychainBundleId(baseAppBundleId:));
@end
