// Probe MobileGlues: does its virtual desktop-GL frontend come up on this
// GLES-only device, and which GL version / extensions does it report?
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void *EGLDisplay, *EGLConfig, *EGLContext, *EGLSurface;
typedef int EGLint, EGLBoolean, EGLenum;

#define EGL_PBUFFER_BIT     0x0001
#define EGL_WINDOW_BIT      0x0004
#define EGL_SURFACE_TYPE    0x3033
#define EGL_RENDERABLE_TYPE 0x3040
#define EGL_OPENGL_BIT      0x0008
#define EGL_NONE            0x3038
#define EGL_WIDTH           0x3057
#define EGL_HEIGHT          0x3056
#define EGL_OPENGL_API      0x30A2
#define EGL_CONTEXT_MAJOR   0x3098
#define EGL_CONTEXT_MINOR   0x30FB
#define EGL_CONTEXT_FLAGS   0x30FC
#define EGL_CONTEXT_OPENGL_PROFILE_MASK_KHR 0x30FD
#define EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT_KHR 0x0001
#define EGL_NO_SURFACE      ((EGLSurface)0)
#define EGL_NO_CONTEXT      ((EGLContext)0)
#define EGL_NO_DISPLAY      ((EGLDisplay)0)

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    int want_major = argc > 1 ? atoi(argv[1]) : 3;
    int want_minor = argc > 2 ? atoi(argv[2]) : 3;

    void *h = dlopen("/data/local/tmp/mg/libmobileglues.so", RTLD_NOW | RTLD_GLOBAL);
    if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }

    EGLDisplay (*getDisplay)(void *) = dlsym(h, "eglGetDisplay");
    EGLBoolean (*initialize)(EGLDisplay, EGLint *, EGLint *) = dlsym(h, "eglInitialize");
    EGLBoolean (*bindAPI)(EGLenum) = dlsym(h, "eglBindAPI");
    EGLBoolean (*chooseConfig)(EGLDisplay, const EGLint *, EGLConfig *, EGLint, EGLint *) = dlsym(h, "eglChooseConfig");
    EGLContext (*createContext)(EGLDisplay, EGLConfig, EGLContext, const EGLint *) = dlsym(h, "eglCreateContext");
    EGLSurface (*createPbuffer)(EGLDisplay, EGLConfig, const EGLint *) = dlsym(h, "eglCreatePbufferSurface");
    EGLBoolean (*makeCurrent)(EGLDisplay, EGLSurface, EGLSurface, EGLContext) = dlsym(h, "eglMakeCurrent");
    EGLint (*getError)(void) = dlsym(h, "eglGetError");
    void *(*getProc)(const char *) = dlsym(h, "eglGetProcAddress");
    const unsigned char *(*glGetString)(unsigned) = (void *) dlsym(h, "glGetString");
    if (!getDisplay || !initialize || !bindAPI || !chooseConfig || !createContext || !makeCurrent) {
        printf("missing egl entry points\n"); return 1;
    }

    EGLDisplay dpy = getDisplay(NULL);
    printf("display=%p\n", dpy);
    EGLint maj = 0, min = 0;
    if (!initialize(dpy, &maj, &min)) { printf("eglInitialize failed 0x%x\n", getError()); return 1; }
    printf("EGL %d.%d\n", maj, min);

    printf("bindAPI(OPENGL) -> %d (err 0x%x)\n", bindAPI(EGL_OPENGL_API), getError());

    EGLint cfgs[][8] = {
        {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT, EGL_NONE},
        {EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT, EGL_NONE},
        {EGL_NONE},
    };
    EGLConfig cfg = NULL;
    EGLint n = 0;
    for (int i = 0; i < 3; i++) {
        n = 0;
        if (chooseConfig(dpy, cfgs[i], &cfg, 1, &n) && n > 0) {
            printf("chooseConfig[%d] ok, n=%d\n", i, n);
            break;
        }
        printf("chooseConfig[%d] failed (err 0x%x)\n", i, getError());
        cfg = NULL;
    }
    if (!cfg) return 1;

    EGLint pb_attr[] = {EGL_WIDTH, 8, EGL_HEIGHT, 8, EGL_NONE};
    EGLSurface pb = createPbuffer ? createPbuffer(dpy, cfg, pb_attr) : EGL_NO_SURFACE;
    printf("pbuffer=%p (err 0x%x)\n", pb, getError());

    EGLint attr[] = {EGL_CONTEXT_MAJOR, want_major, EGL_CONTEXT_MINOR, want_minor,
                     EGL_CONTEXT_OPENGL_PROFILE_MASK_KHR, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT_KHR,
                     EGL_NONE};
    EGLContext ctx = createContext(dpy, cfg, EGL_NO_CONTEXT, attr);
    printf("createContext(GL %d.%d core) -> %p (err 0x%x)\n", want_major, want_minor, ctx, getError());
    if (ctx == EGL_NO_CONTEXT) return 2;

    EGLSurface surf = pb != EGL_NO_SURFACE ? pb : EGL_NO_SURFACE;
    if (!makeCurrent(dpy, surf, surf, ctx)) { printf("makeCurrent failed 0x%x\n", getError()); return 3; }
    if (!glGetString) glGetString = getProc("glGetString");
    printf("GL_VERSION   = %s\n", (const char *) glGetString(0x1F02));
    printf("GL_VENDOR    = %s\n", (const char *) glGetString(0x1F00));
    printf("GL_RENDERER  = %s\n", (const char *) glGetString(0x1F01));
    printf("GLSL         = %s\n", (const char *) glGetString(0x8B8C));
    /* Core profile: the extension list must come through glGetStringi. */
    void *(*getProcAddr)(const char *) = getProc;
    const unsigned char *(*glGetStringi)(unsigned, unsigned) = (void *) getProcAddr("glGetStringi");
    void (*glGetIntegerv)(unsigned, int *) = (void *) getProcAddr("glGetIntegerv");
    int num_ext = 0;
    char *buf = NULL;
    if (glGetIntegerv) glGetIntegerv(0x821D /* GL_NUM_EXTENSIONS */, &num_ext);
    printf("GL_NUM_EXTENSIONS = %d\n", num_ext);
    const char *ext = NULL;
    if (glGetStringi && num_ext > 0) {
        size_t cap = (size_t) num_ext * 48 + 64;
        buf = malloc(cap);
        buf[0] = 0;
        for (int i = 0; i < num_ext; i++) {
            const char *e = (const char *) glGetStringi(0x1F03, (unsigned) i);
            if (!e) continue;
            if (strlen(buf) + strlen(e) + 2 < cap) { strcat(buf, e); strcat(buf, " "); }
        }
        ext = buf;
    }
    if (ext) {
        const char *want[] = {
            "GL_ARB_vertex_array_object", "GL_ARB_uniform_buffer_object", "GL_ARB_sync",
            "GL_ARB_texture_storage", "GL_ARB_direct_state_access", "GL_ARB_buffer_storage",
            "GL_ARB_multi_draw_indirect", "GL_ARB_shader_draw_parameters",
            "GL_ARB_gpu_shader5", "GL_ARB_tessellation_shader", "GL_ARB_compute_shader",
            "GL_ARB_separate_shader_objects", "GL_ARB_map_buffer_range",
            "GL_ARB_instanced_arrays", "GL_ARB_texture_buffer_object", NULL};
        for (int i = 0; want[i]; i++) {
            int found = 0;
            const char *p = ext;
            size_t len = strlen(want[i]);
            while ((p = strstr(p, want[i])) != NULL) {
                if ((p == ext || p[-1] == ' ') && p[len] == ' ') { found = 1; break; }
                p += len;
            }
            printf("  %-36s %s\n", want[i], found ? "yes" : "no");
        }
        printf("  (extensions advertised: %d)\n", num_ext);
    }
    return 0;
}
