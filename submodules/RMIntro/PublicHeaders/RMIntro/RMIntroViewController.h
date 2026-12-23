//
//  RMIntroViewController.h
//  IntroOpenGL
//
//  Created by Ilya Rimchikov on 19/01/14.
//
//

#import <UIKit/UIKit.h>

#define GLES_SILENCE_DEPRECATION

#if !TARGET_OS_MACCATALYST // Catalyst: GLKit/OpenGL ES are unavailable on Mac Catalyst; the intro shows a static logo instead of the GL animation
#import <GLKit/GLKit.h>
#endif

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@class SSignal;

@interface TGAvailableLocalization : NSObject <NSCoding>

@property (nonatomic, strong, readonly) NSString *title;
@property (nonatomic, strong, readonly) NSString *localizedTitle;
@property (nonatomic, strong, readonly) NSString *code;

- (instancetype)initWithTitle:(NSString *)title localizedTitle:(NSString *)localizedTitle code:(NSString *)code;

@end

@interface TGSuggestedLocalization : NSObject

@property (nonatomic, strong, readonly) TGAvailableLocalization *info;
@property (nonatomic, strong, readonly) NSString *continueWithLanguageString;
@property (nonatomic, strong, readonly) NSString *chooseLanguageString;
@property (nonatomic, strong, readonly) NSString *chooseLanguageOtherString;
@property (nonatomic, strong, readonly) NSString *englishLanguageNameString;

- (instancetype)initWithInfo:(TGAvailableLocalization *)info continueWithLanguageString:(NSString *)continueWithLanguageString chooseLanguageString:(NSString *)chooseLanguageString chooseLanguageOtherString:(NSString *)chooseLanguageOtherString englishLanguageNameString:(NSString *)englishLanguageNameString;

@end

#if TARGET_OS_MACCATALYST
// Catalyst: no GLKView/GLKViewDelegate on Mac Catalyst; _glkView is a plain UIView that holds the static logo.
@interface RMIntroViewController : UIViewController<UIScrollViewDelegate>
{
    UIView *_glkView;
#else
@interface RMIntroViewController : UIViewController<UIScrollViewDelegate, GLKViewDelegate>
{
    EAGLContext *_context;
    
    GLKView *_glkView;
#endif
    
    NSArray *_headlines;
    NSArray *_descriptions;
    
    NSMutableArray *_pageViews;
    
    NSInteger _currentPage;
    
    UIScrollView *_pageScrollView;
    UIPageControl *_pageControl;
    
    NSTimer *_updateAndRenderTimer;
    
    BOOL _isOpenGLLoaded;
}

@property (nonatomic) CGRect defaultFrame;

- (instancetype)initWithBackgroundColor:(UIColor *)backgroundColor primaryColor:(UIColor *)primaryColor buttonColor:(UIColor *)buttonColor accentColor:(UIColor *)accentColor regularDotColor:(UIColor *)regularDotColor highlightedDotColor:(UIColor *)highlightedDotColor suggestedLocalizationSignal:(SSignal *)suggestedLocalizationSignal;

@property (nonatomic, copy) void (^startMessaging)(void);
@property (nonatomic, copy) void (^startMessagingInAlternativeLanguage)(NSString *);

@property (nonatomic, copy) UIView *(^createStartButton)(CGFloat);

// VoiceOver: the page indicator is an adjustable element with this label and the value this block returns for the
// shown page (1-based) and the page count; swiping up/down on it shows the next/previous page.
@property (nonatomic, copy) NSString *pageAccessibilityLabel;
@property (nonatomic, copy) NSString *(^pageAccessibilityValue)(NSInteger page, NSInteger count);

- (UIView *)createAnimationSnapshot;
- (UIView *)createTextSnapshot;

- (void)animateIn;

@property (nonatomic) bool isEnabled;

- (void)startTimer;
- (void)stopTimer;

@end

#pragma clang diagnostic pop
