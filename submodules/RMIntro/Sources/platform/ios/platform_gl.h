#include <TargetConditionals.h>
#if TARGET_OS_MACCATALYST
// Catalyst: OpenGL ES does not exist on Mac Catalyst (no <OpenGLES/*> headers). Keep the GL scalar typedefs so that the
// core headers still parse; the GL renderer sources (core/*.c, texture_helper.m) are compiled out on Catalyst and
// RMIntroViewController shows a static logo instead of the animation.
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
#endif
#else
#include <OpenGLES/ES2/gl.h>
#include <OpenGLES/ES2/glext.h>
#endif
