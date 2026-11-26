#import <Foundation/Foundation.h>
#if TARGET_OS_MACCATALYST
// Catalyst: OpenGL ES does not exist on Mac Catalyst (no <OpenGLES/*> headers, no EAGLContext/CAEAGLLayer).
// Keep the GL scalar typedefs and opaque class names so that the declarations in this and dependent headers
// still compile; every GL code path in the implementation files is fenced out with TARGET_OS_MACCATALYST.
#ifndef TG_CATALYST_GL_TYPES_DEFINED
#define TG_CATALYST_GL_TYPES_DEFINED 1
#include <stdint.h>
typedef uint32_t GLenum;
typedef uint8_t GLboolean;
typedef uint32_t GLbitfield;
typedef int8_t GLbyte;
typedef int16_t GLshort;
typedef int32_t GLint;
typedef int32_t GLsizei;
typedef uint8_t GLubyte;
typedef uint16_t GLushort;
typedef uint32_t GLuint;
typedef float GLfloat;
typedef float GLclampf;
typedef int32_t GLfixed;
typedef char GLchar;
typedef void GLvoid;
typedef intptr_t GLintptr;
typedef intptr_t GLsizeiptr;
@class EAGLContext;
@class EAGLSharegroup;
@class CAEAGLLayer;
typedef void *CVOpenGLESTextureCacheRef; // Catalyst: CoreVideo has no OpenGL ES texture cache on Mac Catalyst
typedef void *CVOpenGLESTextureRef;
#endif
#else
#import <OpenGLES/ES2/gl.h>
#endif

@interface TGPaintShader : NSObject

@property (nonatomic, readonly) GLuint program;
@property (nonatomic, readonly) NSDictionary *uniforms;

- (instancetype)initWithVertexShader:(NSString *)vertexShader fragmentShader:(NSString *)fragmentShader attributes:(NSArray *)attributes uniforms:(NSArray *)uniforms;

- (GLuint)uniformForKey:(NSString *)key;

- (void)cleanResources;

@end
