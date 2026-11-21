#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
typedef void *EGLDisplay, *EGLConfig, *EGLContext, *EGLSurface;
typedef int EGLint, EGLBoolean, EGLenum;
#define EGL_PBUFFER_BIT 0x0001
#define EGL_SURFACE_TYPE 0x3033
#define EGL_RENDERABLE_TYPE 0x3040
#define EGL_OPENGL_BIT 0x0008
#define EGL_NONE 0x3038
#define EGL_WIDTH 0x3057
#define EGL_HEIGHT 0x3056
#define EGL_OPENGL_API 0x30A2
#define EGL_NO_SURFACE ((EGLSurface)0)
#define EGL_NO_CONTEXT ((EGLContext)0)
int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    int want_major = argc > 1 ? atoi(argv[1]) : 3;
    int want_minor = argc > 2 ? atoi(argv[2]) : 3;
    void *h = dlopen("/data/local/tmp/zink/libEGL_mesa.so", RTLD_NOW | RTLD_GLOBAL);
    if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }
    EGLDisplay (*getDisplay)(void *) = dlsym(h, "eglGetDisplay");
    EGLBoolean (*initialize)(EGLDisplay, EGLint *, EGLint *) = dlsym(h, "eglInitialize");
    EGLBoolean (*bindAPI)(EGLenum) = dlsym(h, "eglBindAPI");
    EGLBoolean (*chooseConfig)(EGLDisplay, const EGLint *, EGLConfig *, EGLint, EGLint *) = dlsym(h, "eglChooseConfig");
    EGLContext (*createContext)(EGLDisplay, EGLConfig, EGLContext, const EGLint *) = dlsym(h, "eglCreateContext");
    EGLSurface (*createPbuffer)(EGLDisplay, EGLConfig, const EGLint *) = dlsym(h, "eglCreatePbufferSurface");
    EGLBoolean (*makeCurrent)(EGLDisplay, EGLSurface, EGLSurface, EGLContext) = dlsym(h, "eglMakeCurrent");
    void *(*getProcAddress)(const char *) = dlsym(h, "eglGetProcAddress");
    EGLint (*getError)(void) = dlsym(h, "eglGetError");
    EGLDisplay dpy = getDisplay(NULL);
    EGLint maj = 0, min = 0;
    if (!initialize(dpy, &maj, &min)) { printf("eglInit failed 0x%x\n", getError()); return 1; }
    bindAPI(EGL_OPENGL_API);
    EGLint cfg_attr[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT, EGL_NONE};
    EGLConfig cfg = NULL; EGLint n = 0;
    if (!chooseConfig(dpy, cfg_attr, &cfg, 1, &n) || !n) { printf("chooseConfig n=%d 0x%x\n", n, getError()); return 1; }
    EGLint pb_attr[] = {EGL_WIDTH, 4, EGL_HEIGHT, 4, EGL_NONE};
    EGLSurface pb = createPbuffer(dpy, cfg, pb_attr);
    EGLint attr[] = {0x3098, want_major, 0x30FB, want_minor, EGL_NONE};
    EGLContext ctx = createContext(dpy, cfg, EGL_NO_CONTEXT, attr);
    printf("ctx=%p err=0x%x\n", ctx, getError());
    if (ctx == EGL_NO_CONTEXT) return 2;
    if (!makeCurrent(dpy, pb, pb, ctx)) { printf("makeCurrent failed 0x%x\n", getError()); return 3; }
    const unsigned char *(*glGetString)(unsigned) = getProcAddress("glGetString");
    printf("GL_VERSION=%s\n", glGetString ? (const char *) glGetString(0x1F02) : "?");
    printf("GL_RENDERER=%s\n", glGetString ? (const char *) glGetString(0x1F01) : "?");
    printf("GLSL=%s\n", glGetString ? (const char *) glGetString(0x8B8C) : "?");
    return 0;
}
