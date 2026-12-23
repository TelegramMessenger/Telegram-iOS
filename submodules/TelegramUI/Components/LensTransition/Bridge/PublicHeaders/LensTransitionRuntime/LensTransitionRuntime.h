#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
API_AVAILABLE(ios(26.0))
@interface LTTransitionDriver : NSObject
+ (BOOL)isSupported;
+ (nullable id)visibilityAssertionForView:(UIView *)view;
- (nullable instancetype)initWithSource:(UITargetedPreview *)source destination:(UITargetedPreview *)destination pivot:(UITargetedPreview *)pivot container:(UIView *)container sourceIdentity:(nullable UIView *)sourceIdentity alongside:(nullable void (^)(void))alongside;
/// Hides the source's morph view as it collapses into the pivot (set before starting): once it has entered the
/// destination, from where it is a darker disc that shrinks to a speck, and UIKit would leave it at the pivot, a glass
/// droplet, until the whole morph completes. For a close: an opening's droplet sits under its menu.
@property (nonatomic) BOOL hidesCollapsedSource;
- (void)startWithCompletion:(void (^)(void))completion;
@end
NS_ASSUME_NONNULL_END
