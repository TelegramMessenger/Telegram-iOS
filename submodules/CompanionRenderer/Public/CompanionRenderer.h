#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, CompanionComponentKind) {
    CompanionComponentModel, CompanionComponentAnimation, CompanionComponentMaterials,
    CompanionComponentItem, CompanionComponentItemMaterials, CompanionComponentScene, CompanionComponentItemAnimation
};
// A look (figure and hairstyle, by utyan_looks.json id) loaded and decoded, ready to apply. Made on any thread.
@interface CompanionPreparedLook : NSObject
@property(nonatomic, readonly) NSString *figure;
@property(nonatomic, readonly) NSString *hair;
@end

@interface CompanionRenderer : NSObject
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device resourceDirectory:(NSString *)directory error:(NSError **)error;
- (BOOL)setComponentAtURL:(nullable NSURL *)url kind:(CompanionComponentKind)kind socket:(nullable NSString *)socket error:(NSError **)error;
// Utyan in the neutral pose with the tuft, looping `utyan_idle`.
- (BOOL)loadDefault:(NSError **)error;
// Reads and decodes a look: safe on any thread (it touches no renderer state).
+ (nullable CompanionPreparedLook *)prepareLookWithFigure:(NSString *)figure hair:(NSString *)hair resourceDirectory:(NSString *)directory error:(NSError **)error NS_SWIFT_NAME(prepareLook(figure:hair:resourceDirectory:));
// Wears a prepared look, keeping the face, head turn and breathing; a clip playing once is dropped. Main thread.
- (BOOL)applyLook:(CompanionPreparedLook *)look error:(NSError **)error NS_SWIFT_NAME(applyLook(_:));
// The current figure's size in model units (its animation bounds, effects excluded): figures keep their proportions.
@property(nonatomic, readonly) CGSize characterSize;
@property(nonatomic, readonly, nullable) NSString *figure;
@property(nonatomic, readonly, nullable) NSString *hair;
+ (NSArray<NSDictionary *> *)presets;
- (BOOL)applyPreset:(NSString *)identifier files:(NSDictionary<NSString *, NSURL *> *)files error:(NSError **)error NS_SWIFT_NAME(applyPreset(_:files:));
- (NSArray<NSDictionary *> *)componentRows;
@property(nonatomic, readonly) NSString *customizationNotice;
- (void)orbitX:(float)x y:(float)y;
- (void)returnToInitialOrbit;
- (void)zoomBy:(float)factor;
- (void)resetCamera;
// A quick spin about the vertical axis, `turns` full turns over `duration` seconds, fastest midway (an ease in-out).
- (void)spinTurns:(float)turns duration:(float)duration NS_SWIFT_NAME(spin(turns:duration:));
@property(nonatomic, readonly) BOOL isSpinning;
// Scales the item on `socket` about its own center (0 hides it); kept across look changes.
- (void)setItemScale:(float)scale socket:(NSString *)socket NS_SWIFT_NAME(setItemScale(_:socket:));
// How far the spin is, 0...1 (1 when not spinning).
@property(nonatomic, readonly) float spinProgress;

// Behavior. Clip and item names are bundled resources without their suffix ("utyan_kiss"); the regular duck's clip
// names stand for the current figure's own clips.
// Reads a clip ahead of its first `playOnce`, which then does not parse it (a load may run off the main thread
// before the renderer is first used).
- (void)preloadClip:(NSString *)clip NS_SWIFT_NAME(preloadClip(_:));
// Plays a clip once and returns to the loop; the result is the clip's duration in seconds, 0 if it could not play.
- (float)playOnce:(NSString *)clip NS_SWIFT_NAME(playOnce(_:));
// Attaches an item to the `effect` socket for one run of its clip, then removes it.
- (BOOL)playEffect:(NSString *)item clip:(NSString *)clip error:(NSError **)error NS_SWIFT_NAME(playEffect(_:clip:));
@property(nonatomic, readonly) BOOL isPlayingOnce;
// A morph eased toward `weight` at `speed` (1/s) on top of the clip; `node` is a model node ("mesh/eye.L").
- (void)setExpression:(NSString *)morph node:(NSString *)node weight:(float)weight speed:(float)speed;
// A morph that rises to `peak` and falls back within `duration` seconds (a blink).
- (void)pulseExpression:(NSString *)morph node:(NSString *)node peak:(float)peak duration:(float)duration;
- (void)clearExpressions;
// Head turn in radians (yaw: positive to the viewer's right, within 0.7; pitch: positive up, from -0.45 to 0.65), weighted 0...1.
- (void)setLookYaw:(float)yaw pitch:(float)pitch weight:(float)weight;
// Breathing and sway, 0...1.
- (void)setIdleMotion:(float)amount;
// The part under a point of the last rendered frame ("head", "body"), in a view of `size`.
- (nullable NSString *)partAtPoint:(CGPoint)point size:(CGSize)size;

// Encodes into MetalEngine's command buffer. Never commits or waits on the GPU.
- (nullable id<MTLTexture>)encodeFrame:(id<MTLCommandBuffer>)commandBuffer width:(NSUInteger)width height:(NSUInteger)height deltaTime:(float)deltaTime;
@end
NS_ASSUME_NONNULL_END
