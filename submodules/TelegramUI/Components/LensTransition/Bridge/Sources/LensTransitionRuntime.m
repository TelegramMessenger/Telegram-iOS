#import "LensTransitionRuntime/LensTransitionRuntime.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "Identifiers.inc"

// Volatile encoded bytes prevent optimized builds from folding decoded names
// into string/selector sections. These are runtime identifiers, never Swift ABI.
__attribute__((noinline)) static NSString *LTName(LTKey key) {
    char bytes[64];
    for (NSUInteger i = 0; i < sizeof(bytes); i++) {
        bytes[i] = LTNames[key][i] ^ 0xa7;
        if (bytes[i] == 0) break;
    }
    return [NSString stringWithUTF8String:bytes];
}
static SEL LTSelector(LTKey key) { return NSSelectorFromString(LTName(key)); }

@interface LTTransitionState : NSObject {
@public
    UITargetedPreview *origin;
    UITargetedPreview *destination;
    UITargetedPreview *pivot;
    UIView *host;
    UIView *detached;
    UIView *menu;
    void (^animations)(void);
    void (^completion)(void);
    NSArray *watchers;
}
@end
@implementation LTTransitionState @end

// UIKit's morph views of a window, in its morph containers (its direct subviews while a morph runs). The morph view is
// `UIKit.MagicMorphView` on iOS 27 and `_UIMagicMorphView` on 26.5; a later rename finds none, and nothing is hidden.
static void LTCollectMorphViews(UIView *view, NSArray<Class> *morphClasses, NSMutableArray<UIView *> *result) {
    for (Class morphClass in morphClasses) {
        if ([view isKindOfClass:morphClass]) { [result addObject:view]; return; }
    }
    for (UIView *subview in view.subviews) LTCollectMorphViews(subview, morphClasses, result);
}
static NSArray<UIView *> *LTMorphViews(UIWindow *window) {
    Class containerClass = NSClassFromString(LTName(LTMorphContainer));
    NSMutableArray<Class> *morphClasses = [NSMutableArray new];
    for (NSNumber *key in @[@(LTMorphView), @(LTMorphViewLegacy)]) {
        Class morphClass = NSClassFromString(LTName((LTKey)key.unsignedIntegerValue));
        if (morphClass) [morphClasses addObject:morphClass];
    }
    NSMutableArray<UIView *> *result = [NSMutableArray new];
    if (!window || !containerClass || morphClasses.count == 0) return result;
    for (UIView *subview in window.subviews) {
        if ([subview isKindOfClass:containerClass]) LTCollectMorphViews(subview, morphClasses, result);
    }
    return result;
}

// A morph view's final on-screen size: its model geometry, which the morph does not change while it runs.
static CGFloat LTFinalSize(UIView *view) {
    CGRect rect = [view.layer convertRect:view.layer.bounds toLayer:nil];
    return MAX(rect.size.width, rect.size.height);
}
// Follows one morph view that ends at the pivot (a closing menu collapsing into it) and hides it once it has entered the
// destination's frame (been outside it, then wholly inside): from then on it no longer shapes the merge, and is a darker
// disc in the button that shrinks to a speck under its icon. One that never was outside is hidden once its on-screen
// size has come down to its final size after being larger; its spring overshoots below that size and grows back to it,
// and UIKit keeps it, a glass droplet, until the whole morph completes. A new
// view that never was larger (no collapse, as under Reduce Motion) is left alone; one taken over from a running morph
// is already collapsing (a close a frame into its opening finds the menu's view still at the pivot's size), so it is
// hidden at once. Hidden, not alpha 0: UIKit sets a morph view's alpha back every frame, while it keeps its hidden state
// (paused in lldb, either one removed the droplet). It cannot fade: an opacity animation on it showed in its
// presentation layer, but on screen the disc kept its full darkness down to a nominal opacity of 0.09 (Simulator B).
@interface LTCollapseWatcher : NSObject
- (instancetype)initWithView:(UIView *)view destination:(CGRect)destination collapsing:(BOOL)collapsing;
- (void)finish;
- (void)cancel;
@end
@implementation LTCollapseWatcher {
    __weak UIView *_view;
    CGFloat _finalSize;
    CGRect _destination;
    BOOL _wasLarger;
    BOOL _wasOutside;
    BOOL _hid;
    CFTimeInterval _deadline;
    CADisplayLink *_link;
}
- (instancetype)initWithView:(UIView *)view destination:(CGRect)destination collapsing:(BOOL)collapsing {
    self = [super init];
    if (self) {
        _view = view;
        _finalSize = LTFinalSize(view);
        _destination = destination;
        _wasLarger = collapsing;
        _deadline = CACurrentMediaTime() + 2.0;
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    return self;
}
- (void)tick:(CADisplayLink *)link {
    UIView *view = _view;
    if (!view.window || view.hidden || CACurrentMediaTime() > _deadline) { [self stopLink]; return; }
    CALayer *layer = view.layer.presentationLayer ?: view.layer;
    CGRect rect = [layer convertRect:layer.bounds toLayer:nil];
    BOOL inside = !CGRectIsNull(_destination) && CGRectContainsRect(CGRectInset(_destination, -0.5, -0.5), rect);
    BOOL larger = MAX(rect.size.width, rect.size.height) > _finalSize + 0.5;
    _wasLarger = _wasLarger || larger;
    _wasOutside = _wasOutside || (larger && !inside);
    if (!_wasLarger) return;
    // Larger than its final size, it is hidden only once it has entered the destination.
    if (larger && !(inside && _wasOutside)) return;
    [self hide];
}
- (void)hide {
    _view.hidden = YES;
    _hid = YES;
    [self stopLink];
}
- (void)stopLink { [_link invalidate]; _link = nil; }
// UIKit removes the view with the rest of the morph right after its completion.
- (void)finish { [self stopLink]; }
// A newer transition takes the morph over and may keep the view: show it again first.
- (void)cancel {
    [self stopLink];
    if (_hid) _view.hidden = NO;
    _hid = NO;
}
@end
static char LTStateKey;
static LTTransitionState *LTState(id object) { return objc_getAssociatedObject(object, &LTStateKey); }
static void LTAttach(id object, LTTransitionState *state) { objc_setAssociatedObject(object, &LTStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
static id LTOrigin(id o, SEL s) { return LTState(o)->origin; }
static id LTGetPivot(id o, SEL s) { return LTState(o)->pivot; }
static id LTGetDestination(id o, SEL s) { return LTState(o)->destination; }
static id LTGetHost(id o, SEL s) { return LTState(o)->host; }
static id LTGetDetached(id o, SEL s) { return LTState(o)->detached; }
static id LTGetMenu(id o, SEL s) { return LTState(o)->menu; }
static id LTNil(id o, SEL s) { return nil; }
static id LTEmpty(id o, SEL s) { return @[]; }
static BOOL LTYes(id o, SEL s) { return YES; }
static BOOL LTNo(id o, SEL s) { return NO; }
static void LTIgnore(id o, SEL s) {}
static void LTGetBackground(id o, SEL s, BOOL visible) {}
static void LTFinish(id o, SEL s) {
    LTTransitionState *state = LTState(o);
    void (^block)(void) = state->completion;
    state->completion = nil;
    state->animations = nil;
    for (LTCollapseWatcher *watcher in state->watchers) [watcher finish];
    state->watchers = nil;
    if (block) block();
}
static void LTAnimate(id o, SEL s) { void (^block)(void) = LTState(o)->animations; if (block) block(); }

// Compare complete ABI signatures, ignoring only numeric argument offsets.
static BOOL LTMatches(Class cls, LTKey key, const char *types) {
    Method method = class_getInstanceMethod(cls, LTSelector(key));
    if (!method) return NO;
    NSMethodSignature *actual = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    NSMethodSignature *expected = [NSMethodSignature signatureWithObjCTypes:types];
    if (strcmp(actual.methodReturnType, expected.methodReturnType) || actual.numberOfArguments != expected.numberOfArguments) return NO;
    for (NSUInteger i = 0; i < actual.numberOfArguments; i++) {
        if (strcmp([actual getArgumentTypeAtIndex:i], [expected getArgumentTypeAtIndex:i])) return NO;
    }
    return YES;
}
static Class LTCoordinatorClass, LTControllerClass, LTMenuClass, LTAlongsideClass;
static BOOL LTAdd(Class cls, LTKey key, IMP imp, const char *types) { return class_addMethod(cls, LTSelector(key), imp, types); }
static BOOL LTPrepare(void) {
    static dispatch_once_t once;
    static BOOL supported;
    dispatch_once(&once, ^{
        Class base = NSClassFromString(LTName(LTCoordinator));
        struct { LTKey key; const char *types; IMP imp; } overrides[] = {
            {LTFrom, "@@:", (IMP)LTOrigin}, {LTAttachment, "@@:", (IMP)LTOrigin},
            {LTPivot, "@@:", (IMP)LTGetPivot}, {LTUsesDestination, "B@:", (IMP)LTYes},
            {LTContent, "@@:", (IMP)LTNil}, {LTAccessories, "@@:", (IMP)LTEmpty},
            {LTDragging, "B@:", (IMP)LTNo}, {LTBackground, "v@:B", (IMP)LTGetBackground}
        };
        if (!base || !LTMatches(base, LTInitialize, "@@:@@") || !LTMatches(base, LTStart, "v@:") ||
            !LTMatches(base, LTAlongside, "v@:@") ||
            !LTMatches(UIView.class, LTVisibility, "@@:d")) return;
        for (NSUInteger i = 0; i < sizeof(overrides) / sizeof(overrides[0]); i++) {
            if (!LTMatches(base, overrides[i].key, overrides[i].types)) return;
        }
        Class coordinator = objc_allocateClassPair(base, "LTNativeTransition", 0);
        Class controller = objc_allocateClassPair(NSObject.class, "LTTransitionContext", 0);
        Class menu = objc_allocateClassPair(UIView.class, "LTTransitionDestination", 0);
        Class alongside = objc_allocateClassPair(NSObject.class, "LTTransitionActions", 0);
        BOOL valid = coordinator && controller && menu && alongside;
        if (valid) {
            for (NSUInteger i = 0; i < sizeof(overrides) / sizeof(overrides[0]); i++) {
                valid &= LTAdd(coordinator, overrides[i].key, overrides[i].imp, overrides[i].types);
            }
            valid &= LTAdd(controller, LTLayout, (IMP)LTNil, "@@:");
            valid &= LTAdd(controller, LTFlock, (IMP)LTNil, "@@:");
            valid &= LTAdd(controller, LTMenu, (IMP)LTGetMenu, "@@:");
            valid &= LTAdd(controller, LTHost, (IMP)LTGetHost, "@@:");
            valid &= LTAdd(controller, LTDetached, (IMP)LTGetDetached, "@@:");
            valid &= LTAdd(controller, LTEndHiding, (IMP)LTIgnore, "v@:");
            valid &= LTAdd(menu, LTDestination, (IMP)LTGetDestination, "@@:");
            valid &= LTAdd(alongside, LTRunAnimations, (IMP)LTAnimate, "v@:");
            valid &= LTAdd(alongside, LTRunCompletions, (IMP)LTFinish, "v@:");
        }
        if (!valid) {
            if (coordinator) objc_disposeClassPair(coordinator);
            if (controller) objc_disposeClassPair(controller);
            if (menu) objc_disposeClassPair(menu);
            if (alongside) objc_disposeClassPair(alongside);
            return;
        }
        objc_registerClassPair(coordinator); objc_registerClassPair(controller);
        objc_registerClassPair(menu); objc_registerClassPair(alongside);
        LTCoordinatorClass = coordinator; LTControllerClass = controller;
        LTMenuClass = menu; LTAlongsideClass = alongside;
        supported = YES;
    });
    return supported;
}

static NSMapTable<UIView *, LTTransitionDriver *> *LTActiveTransitions;

@implementation LTTransitionDriver {
    id _native;
    id _context;
    id _actions;
    BOOL _started;
    BOOL _tookOver;
}
+ (BOOL)isSupported { return LTPrepare(); }
+ (id)visibilityAssertionForView:(UIView *)view {
    SEL selector = LTSelector(LTVisibility);
    if (!LTMatches(view.class, LTVisibility, "@@:d")) return nil;
    return ((id (*)(id, SEL, CGFloat))objc_msgSend)(view, selector, 0);
}
- (instancetype)initWithSource:(UITargetedPreview *)source destination:(UITargetedPreview *)destination pivot:(UITargetedPreview *)pivot container:(UIView *)container sourceIdentity:(UIView *)sourceIdentity alongside:(void (^)(void))alongside {
    NSAssert(NSThread.isMainThread, @"Transition must be created on the main thread");
    if (!LTPrepare()) return nil;
    self = [super init];
    if (self) {
        LTTransitionState *state = [LTTransitionState new];
        state->origin = source; state->destination = destination; state->pivot = pivot;
        state->host = container;
        // Distinct from the source target's container: selects UIKit's pivot path.
        state->detached = [UIView new];
        state->menu = [LTMenuClass new];
        // Separate state avoids a state -> menu -> state retention cycle.
        LTTransitionState *menuState = [LTTransitionState new];
        menuState->destination = destination;
        LTAttach(state->menu, menuState);
        state->animations = [alongside copy];
        _context = [LTControllerClass new]; LTAttach(_context, state);
        _actions = [LTAlongsideClass new]; LTAttach(_actions, state);
        // Explicit init-family ownership across the dynamically resolved call.
        typedef id (*Initialize)(id __attribute__((ns_consumed)), SEL, id, id) __attribute__((ns_returns_retained));
        if (!LTActiveTransitions) LTActiveTransitions = [NSMapTable weakToWeakObjectsMapTable];
        LTTransitionDriver *previous = [LTActiveTransitions objectForKey:sourceIdentity ?: source.view];
        id previousNative = previous && previous->_started && LTState(previous->_actions)->completion ? previous->_native : nil;
        _tookOver = previousNative != nil;
        if (previousNative) {
            // UIKit hands this transition the running morph: it sees the previous one's views as they are.
            LTTransitionState *previousState = LTState(previous->_actions);
            for (LTCollapseWatcher *watcher in previousState->watchers) [watcher cancel];
            previousState->watchers = nil;
        }
        _native = ((Initialize)objc_msgSend)([LTCoordinatorClass alloc], LTSelector(LTInitialize), _context, previousNative);
        if (!_native) return nil;
        // UIKit transfers the active morph, including its source-side portals.
        // Independent coordinators leave the older return visible behind a reopen.
        // A profile's return snapshot and live button share this logical identity.
        [LTActiveTransitions setObject:self forKey:sourceIdentity ?: source.view];
        if (!sourceIdentity) [LTActiveTransitions setObject:self forKey:destination.view];
        LTAttach(_native, state);
        ((void (*)(id, SEL, id))objc_msgSend)(_native, LTSelector(LTAlongside), _actions);
    }
    return self;
}
- (void)startWithCompletion:(void (^)(void))completion {
    NSAssert(NSThread.isMainThread && !_started, @"Transition must start once on the main thread");
    _started = YES;
    // Always use presentation semantics. Closing reverses previews; UIKit's
    // dismissal mode would remove the caller's host from its hierarchy.
    // Install before starting: disabled animations can finish synchronously.
    LTTransitionState *state = LTState(_actions);
    state->completion = [completion copy];
    UIWindow *window = state->host.window;
    // Each morph view's final on-screen size before this transition starts.
    NSMapTable<UIView *, NSNumber *> *before = _hidesCollapsedSource ? [NSMapTable strongToStrongObjectsMapTable] : nil;
    for (UIView *view in _hidesCollapsedSource ? LTMorphViews(window) : @[]) {
        [before setObject:@(LTFinalSize(view)) forKey:view];
    }
    ((void (*)(id, SEL))objc_msgSend)(_native, LTSelector(LTStart));
    // A transition that already completed (animations disabled) has nothing left to hide.
    if (!_hidesCollapsedSource || !state->completion) return;
    // The morph views ending at the pivot's size: the source collapsing into it. New ones, and, when this transition takes
    // a running morph over (a close during the opening), the ones it inherits; any other view already there belongs to
    // another transition.
    CGFloat pivotSize = MAX(state->pivot.size.width, state->pivot.size.height) + 0.5;
    // This transition's destination, on screen in the morph's window. Not a morph view's model frame: UIKit's transform
    // views between the container and them are offset until the morph ends.
    UITargetedPreview *destination = state->destination;
    UIView *destinationContainer = destination.target.container;
    CGRect destinationFrame = CGRectNull;
    if (destinationContainer.window && window) {
        CGSize size = destination.size;
        CGPoint center = destination.target.center;
        CGRect rect = CGRectMake(center.x - size.width * 0.5, center.y - size.height * 0.5, size.width, size.height);
        destinationFrame = [destinationContainer.window convertRect:[destinationContainer convertRect:rect toView:nil] toWindow:window];
    }
    NSMutableArray<LTCollapseWatcher *> *watchers = [NSMutableArray new];
    for (UIView *view in LTMorphViews(window)) {
        if (LTFinalSize(view) > pivotSize) continue;
        BOOL inherited = [before objectForKey:view] != nil;
        if (inherited && !_tookOver) continue;
        [watchers addObject:[[LTCollapseWatcher alloc] initWithView:view destination:destinationFrame collapsing:inherited]];
    }
    state->watchers = watchers;
}
@end
