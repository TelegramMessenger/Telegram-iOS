#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

typedef enum {
    NSObjectAssociationPolicyRetain = 0,
    NSObjectAssociationPolicyCopy = 1
} NSObjectAssociationPolicy;

@interface RuntimeUtils : NSObject

+ (void)swizzleInstanceMethodOfClass:(Class _Nonnull)targetClass currentSelector:(SEL _Nonnull)currentSelector newSelector:(SEL _Nonnull)newSelector;
+ (void)swizzleInstanceMethodOfClass:(Class _Nonnull)targetClass currentSelector:(SEL _Nonnull)currentSelector withAnotherClass:(Class _Nonnull)anotherClass newSelector:(SEL _Nonnull)newSelector;
+ (void)swizzleClassMethodOfClass:(Class _Nonnull)targetClass currentSelector:(SEL _Nonnull)currentSelector newSelector:(SEL _Nonnull)newSelector;
+ (void * _Nullable)getMethodOfClass:(Class _Nonnull)targetClass selector:(SEL _Nonnull)selector;
+ (void)replaceMethodImplementationOfClass:(Class _Nonnull)targetClass selector:(SEL _Nonnull)selector replacement:(IMP _Nonnull)replacement;
+ (CALayer * _Nonnull)makeLayerHostCopy:(CALayer * _Nonnull)another;

/// Runs `block` and returns the Objective-C exception it threw, if any, instead of letting it terminate the app.
/// Only for system APIs that report failures by throwing (AVCaptureSession's add methods); Swift cannot catch these.
+ (NSException * _Nullable)catchExceptionIn:(void (NS_NOESCAPE ^ _Nonnull)(void))block NS_SWIFT_NAME(catchException(in:));

@end

@interface NSObject (AssociatedObject)

- (void)setAssociatedObject:(id _Nullable)object forKey:(void const * _Nonnull)key;
- (void)setAssociatedObject:(id _Nullable)object forKey:(void const * _Nonnull)key associationPolicy:(NSObjectAssociationPolicy)associationPolicy;
- (id _Nullable)associatedObjectForKey:(void const * _Nonnull)key;
- (bool)checkObjectIsKindOfClass:(Class _Nonnull)targetClass;
- (void)setClass:(Class _Nonnull)newClass;
+ (NSArray<NSString *> * _Nonnull)getIvarList:(Class _Nonnull)classValue;
- (id _Nullable)getIvarValue:(NSString * _Nonnull)name;

- (NSNumber * _Nullable)floatValueForKeyPath:(NSString * _Nonnull)keyPath;

@end

SEL _Nonnull makeSelectorFromString(NSString * _Nonnull string);

