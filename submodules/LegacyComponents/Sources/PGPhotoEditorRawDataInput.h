#import "GPUImageOutput.h"

#if TARGET_OS_MACCATALYST
// Catalyst: no OpenGL ES constants on Mac Catalyst; use the literal GL enum values so these enums keep their values.
typedef enum {
    GPUPixelFormatBGRA = 0x80E1, // GL_BGRA
    GPUPixelFormatRGBA = 0x1908, // GL_RGBA
    GPUPixelFormatRGB = 0x1907 // GL_RGB
} GPUPixelFormat;

typedef enum {
    GPUPixelTypeUByte = 0x1401, // GL_UNSIGNED_BYTE
    GPUPixelTypeFloat = 0x1406 // GL_FLOAT
} GPUPixelType;
#else
typedef enum {
    GPUPixelFormatBGRA = GL_BGRA,
    GPUPixelFormatRGBA = GL_RGBA,
    GPUPixelFormatRGB = GL_RGB
} GPUPixelFormat;

typedef enum {
    GPUPixelTypeUByte = GL_UNSIGNED_BYTE,
    GPUPixelTypeFloat = GL_FLOAT
} GPUPixelType;
#endif

@interface PGPhotoEditorRawDataInput : GPUImageOutput

- (instancetype)initWithBytes:(GLubyte *)bytesToUpload size:(CGSize)imageSize;
- (instancetype)initWithBytes:(GLubyte *)bytesToUpload size:(CGSize)imageSize pixelFormat:(GPUPixelFormat)pixelFormat;
- (instancetype)initWithBytes:(GLubyte *)bytesToUpload size:(CGSize)imageSize pixelFormat:(GPUPixelFormat)pixelFormat type:(GPUPixelType)pixelType;

@property (nonatomic, assign) GPUPixelFormat pixelFormat;
@property (nonatomic, assign) GPUPixelType   pixelType;

- (void)updateDataWithBytes:(GLubyte *)bytesToUpload size:(CGSize)imageSize;
- (void)processData;
- (void)processDataForTimestamp:(CMTime)frameTime;
- (CGSize)outputImageSize;
- (void)invalidate;

@end
