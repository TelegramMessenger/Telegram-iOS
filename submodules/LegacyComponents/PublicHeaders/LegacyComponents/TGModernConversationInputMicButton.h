#import <UIKit/UIKit.h>

@class TGModernConversationInputMicButton;

@protocol TGModernConversationInputMicButtonLock <NSObject>

- (void)updateLockness:(CGFloat)lockness;

@end

@protocol TGModernConversationInputMicButtonDecoration <NSObject>

- (void)updateLevel:(CGFloat)level;
- (void)setColor:(UIColor *)color;
- (void)stopAnimating;
- (void)startAnimating;

@end

@protocol TGModernConversationInputMicButtonPresentation <NSObject>

- (UIView *)view;
- (void)setUserInteractionEnabled:(bool)enabled;
- (void)present;
- (void)dismiss;

@end

@protocol TGModernConversationInputMicButtonDelegate <NSObject>

@optional

// Whether a touch down on the button is a press (one too soon after the last may not be). One that isn't does nothing,
// however long it is held. Without it every touch is.
- (bool)micButtonInteractionShouldBegin;
- (void)micButtonInteractionBegan;
- (void)micButtonInteractionCancelled:(CGPoint)velocity;
- (void)micButtonInteractionCompleted:(CGPoint)velocity;
- (void)micButtonInteractionUpdate:(CGPoint)value;
- (void)micButtonInteractionLocked;
- (void)micButtonInteractionRequestedLockedAction;
- (void)micButtonInteractionStopped;
- (void)micButtonInteractionUpdateCancelTranslation:(CGFloat)translation;

- (bool)micButtonShouldLock;

- (id<TGModernConversationInputMicButtonPresentation>)micButtonPresenter;
- (UIView<TGModernConversationInputMicButtonDecoration> *)micButtonDecoration;
- (UIView<TGModernConversationInputMicButtonLock> *)micButtonLock;

// A third target for the recording, up and to the left of the button, between locking (up) and cancelling (left).
// Asked for on every recording; nil offers none. Its lockness follows a drag towards it, and a drag past it (or a
// flick towards it) calls -micButtonInteractionDictate, which returns whether the host took the recording over
// (if not, the recording is locked instead).
- (UIView<TGModernConversationInputMicButtonLock> *)micButtonDictationTarget;
- (bool)micButtonInteractionDictate;

@end

@interface TGModernConversationInputMicPallete : NSObject

@property (nonatomic, readonly) bool isDark;
@property (nonatomic, readonly) UIColor *buttonColor;
@property (nonatomic, readonly) UIColor *iconColor;

@property (nonatomic, readonly) UIColor *backgroundColor;
@property (nonatomic, readonly) UIColor *borderColor;
@property (nonatomic, readonly) UIColor *lockColor;

@property (nonatomic, readonly) UIColor *textColor;
@property (nonatomic, readonly) UIColor *secondaryTextColor;
@property (nonatomic, readonly) UIColor *recordingColor;

+ (instancetype)palleteWithDark:(bool)dark buttonColor:(UIColor *)buttonColor iconColor:(UIColor *)iconColor backgroundColor:(UIColor *)backgroundColor borderColor:(UIColor *)borderColor lockColor:(UIColor *)lockColor textColor:(UIColor *)textColor secondaryTextColor:(UIColor *)secondaryTextColor recordingColor:(UIColor *)recordingColor;

@end

@protocol TGModernConversationInputMicButtonLockPanelView <NSObject>

- (void)updateSize:(CGSize)size;

@end

@interface TGModernConversationInputMicButton : UIButton

@property (nonatomic, weak) id<TGModernConversationInputMicButtonDelegate> delegate;

@property (nonatomic, strong) TGModernConversationInputMicPallete *pallete;
@property (nonatomic) CGPoint centerOffset;
@property (nonatomic, strong) UIImage *icon;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, assign) bool blocking;
@property (nonatomic, readonly) bool locked;
@property (nonatomic) bool fadeDisabled;
// Set while the host animates the decoration out itself (flying it into the sent message): -animateOut: then
// leaves the decoration alone and does not dismiss the presentation; the host calls -dismiss when it is done.
@property (nonatomic) bool decorationAnimatesOutExternally;
// How fast the finger was going (points per second, in this button) when the drag reached the dictation target: the
// target's circle flies on with it.
@property (nonatomic, readonly) CGPoint dictationCommitVelocity;
// The icon on the recording's circle (the send glyph once the recording is locked) and the view it is in, nil while no
// recording is shown: a host may show something of its own in that view instead of the icon.
@property (nonatomic, readonly) UIView *innerIconWrapperView;
@property (nonatomic, readonly) UIImageView *innerIconView;
// Set while another screen draws the recording (the dual round video's): none of the button's recording is on screen,
// so its display link, which only moves those views, stays paused.
@property (nonatomic) bool visualsSuppressed;
// Whether it has asked its display link to run (tests: a test process has no display link).
@property (nonatomic, readonly) bool isDisplayLinkRunning;

- (void)animateIn;
- (void)animateOut:(BOOL)toSmallSize;
- (void)addMicLevel:(CGFloat)level;
- (void)dismiss;
- (void)reset;
// Drops the current interaction, as if the button had never been pressed: stops responding to the touch it tracks,
// clears a lock and stops the lock that a cancelled touch commits a second later. The delegate hears nothing of it.
// For a press the host could not turn into a recording (a system prompt took the touch).
- (void)cancelInteraction;

- (void)updateOverlay;

- (void)_commitLocked;
// Locks as a drag to the lock does, also for the touch still down: its release then sends nothing (a drag to the lock
// ends its touch; `_commitLocked` alone leaves it processed, so lifting the finger completed the recording).
- (void)_commitLockedEndingTouch;

- (void)setHidesPanelOnLock;
- (UIView<TGModernConversationInputMicButtonLockPanelView> *)createLockPanelView;

@end
