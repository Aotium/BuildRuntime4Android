#include <jni.h>
#include <android/log.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>

#define TAG "jvmtest"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

#define OUT_MAX (256 * 1024)
static char g_out[OUT_MAX];
static size_t g_len;

static void out(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    if (g_len + 1 < OUT_MAX) {
        int n = vsnprintf(g_out + g_len, OUT_MAX - g_len, fmt, ap);
        if (n > 0) {
            g_len += (size_t) n;
            if (g_len > OUT_MAX - 1) g_len = OUT_MAX - 1;
        }
    }
    va_end(ap);
}

/* Bionic's loader only searches the app's nativeLibraryDir, so every JRE
 * library has to be dlopen()ed by absolute path before the VM asks for it by
 * soname. Order matters only in that libjava must be in before libjvm is
 * initialised; RTLD_GLOBAL makes the sonames resolvable afterwards. */
static const char *const kPreload[] = {
        /* libc++_shared is a DT_NEEDED of every JRE library, and the app's
         * linker namespace does not search filesDir, so every library below has
         * to be loaded by absolute path. */
        "libjli.so", "libjava.so", "libverify.so", "libzip.so", "libjimage.so",
        "libnet.so", "libnio.so", "libextnet.so", "libinstrument.so",
        "libmanagement.so", "libmanagement_ext.so", "libj2pkcs11.so",
        "libj2gss.so", "libsleef.so", "libsyslookup.so", "libjsig.so", NULL
};

struct run_args {
    const char *jre;
    const char *tmp;
    const char *classpath;
    const char *main_class;
    int heap_mb;
    const char *gc;
    const char *result_file;
    const char *gc_log;
    const char *error_file;
    const char *agent_jar;
};

static void *run_vm(void *opaque) {
    struct run_args *a = (struct run_args *) opaque;
    char path[1024];

    /* ---- 1. preload the JRE's own libraries ------------------------------ */
    snprintf(path, sizeof(path), "%s/lib/libc++_shared.so", a->jre);
    void *cxx = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
    out("[native] libc++_shared.so %s\n", cxx ? "ok" : dlerror());

    /* libjvm.so has no DT_NEEDED on the JDK libraries, but libjava.so does need
     * it, so the VM library goes in first. */
    snprintf(path, sizeof(path), "%s/lib/server/libjvm.so", a->jre);
    void *jvm_lib = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
    if (!jvm_lib) {
        out("[native] FATAL dlopen(libjvm.so) failed: %s\n", dlerror());
        return NULL;
    }
    out("[native] libjvm.so at %p\n", jvm_lib);

    /* The JDK libraries depend on each other (libnio -> libnet, libzip ->
     * libjava, ...), so keep retrying until a pass makes no progress. */
    int loaded = 0, miss = 0;
    const int count = (int) (sizeof(kPreload) / sizeof(kPreload[0])) - 1;
    int done[32] = {0};
    for (int pass = 0; pass < 4; pass++) {
        miss = 0;
        for (int i = 0; i < count; i++) {
            if (done[i]) continue;
            snprintf(path, sizeof(path), "%s/lib/%s", a->jre, kPreload[i]);
            if (dlopen(path, RTLD_NOW | RTLD_GLOBAL)) {
                done[i] = 1;
                loaded++;
            } else {
                miss++;
                if (pass == 3) LOGI("preload miss %s: %s", kPreload[i], dlerror());
            }
        }
        if (miss == 0) break;
    }
    out("[native] preloaded %d libs, %d missing\n", loaded, miss);

    typedef jint (*create_fn)(JavaVM **, void **, void *);
    typedef jint (*defaults_fn)(JavaVMInitArgs *);
    create_fn create = (create_fn) dlsym(jvm_lib, "JNI_CreateJavaVM");
    defaults_fn defaults = (defaults_fn) dlsym(jvm_lib, "JNI_GetDefaultJavaVMInitArgs");
    if (!create) {
        out("[native] FATAL no JNI_CreateJavaVM: %s\n", dlerror());
        return NULL;
    }
    out("[native] JNI_CreateJavaVM=%p JNI_GetDefaultJavaVMInitArgs=%p\n",
        (void *) create, (void *) defaults);

    /* Mode names may carry a "+cl" suffix (class+load logging) for diagnostics. */
    char mode[32];
    snprintf(mode, sizeof(mode), "%s", a->gc ? a->gc : "serial");
    char *plus = strchr(mode, '+');
    if (plus) *plus = '\0';
    const int classlog = a->gc && strstr(a->gc, "+cl") != NULL;

    /* ---- 2. VM options --------------------------------------------------- */
    static char opt[16][1024];
    JavaVMOption opts[16];
    int n = 0;
#define ADD_OPT(...) do { \
        snprintf(opt[n], sizeof(opt[0]), __VA_ARGS__); \
        opts[n].optionString = opt[n]; \
        opts[n].extraInfo = NULL; \
        out("[native] vmopt %s\n", opt[n]); \
        n++; \
    } while (0)

    ADD_OPT("-Djava.home=%s", a->jre);
    ADD_OPT("-Djava.io.tmpdir=%s", a->tmp);
    ADD_OPT("-Duser.home=%s", a->tmp);
    ADD_OPT("-Duser.dir=%s", a->tmp);
    ADD_OPT("-Djava.class.path=%s", a->classpath);
    ADD_OPT("-Djava.awt.headless=true");
    ADD_OPT("-Dtessera.out=%s", a->result_file);
    ADD_OPT("-Xmx%dm", a->heap_mb);
    ADD_OPT("-Xms64m");
    /* /tmp does not exist for an app; JDK 28 honours AltTempDir for its own
     * scratch files (perf memory, hsperfdata, jspawnhelper). */
    ADD_OPT("-XX:AltTempDir=%s", a->tmp);
    ADD_OPT("-XX:+PerfDisableSharedMem");
    ADD_OPT("-XX:ErrorFile=%s", a->error_file);
    ADD_OPT("-Xlog:gc:file=%s", a->gc_log);
    if (classlog) {
        ADD_OPT("-Xlog:class+load=info:file=%s/classload.log", a->tmp);
    }
    if (a->agent_jar && a->agent_jar[0]) {
        ADD_OPT("-javaagent:%s", a->agent_jar);
    }
    if (a->gc && strcmp(mode, "aotout") == 0) {
        char cache[1024];
        snprintf(cache, sizeof(cache), "%s/app.aot", a->tmp);
        ADD_OPT("-XX:AOTCacheOutput=%s", cache);
        ADD_OPT("-XX:+UseSerialGC");
        ADD_OPT("-Xlog:aot=info:file=%s/aot.log", a->tmp);
    } else if (a->gc && strcmp(mode, "aotcreate") == 0) {
        char cache[1024], conf[1024];
        snprintf(cache, sizeof(cache), "%s/app.aot", a->tmp);
        snprintf(conf, sizeof(conf), "%s/app.aot.config", a->tmp);
        ADD_OPT("-XX:AOTMode=create");
        ADD_OPT("-XX:AOTConfiguration=%s", conf);
        ADD_OPT("-XX:AOTCache=%s", cache);
        ADD_OPT("-XX:+UseSerialGC");
        ADD_OPT("-Xlog:aot=info:file=%s/aot.log", a->tmp);
    } else if (a->gc && strcmp(mode, "aotin") == 0) {
        char cache[1024];
        snprintf(cache, sizeof(cache), "%s/app.aot", a->tmp);
        ADD_OPT("-XX:AOTCache=%s", cache);
        ADD_OPT("-XX:+UseSerialGC");
        ADD_OPT("-Xlog:aot=info:file=%s/aot.log", a->tmp);
    } else if (a->gc && strcmp(mode, "zgc") == 0) {
        ADD_OPT("-XX:+UseZGC");
        /* HotSpot's NUMA hooks call set_mempolicy(2), which Android's seccomp
         * filter kills with SIGSYS; ZGC triggers that path. */
        ADD_OPT("-XX:-UseNUMA");
    } else if (a->gc && strcmp(mode, "g1") == 0) {
        ADD_OPT("-XX:+UseG1GC");
    } else {
        ADD_OPT("-XX:+UseSerialGC");
    }
#undef ADD_OPT

    JavaVMInitArgs ia;
    memset(&ia, 0, sizeof(ia));
    ia.version = JNI_VERSION_1_6;
    ia.nOptions = n;
    ia.options = opts;
    ia.ignoreUnrecognized = JNI_FALSE;

    if (defaults) {
        JavaVMInitArgs probe;
        memset(&probe, 0, sizeof(probe));
        probe.version = JNI_VERSION_1_6;
        out("[native] JNI_GetDefaultJavaVMInitArgs -> %d\n", defaults(&probe));
    }

    /* ---- 3. create the VM on this fresh thread --------------------------- */
    JNIEnv *env = NULL;
    JavaVM *vm = NULL;
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    jint rc = create(&vm, (void **) &env, &ia);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    long ms = (t1.tv_sec - t0.tv_sec) * 1000L + (t1.tv_nsec - t0.tv_nsec) / 1000000L;
    out("[native] JNI_CreateJavaVM -> %d in %ld ms (vm=%p env=%p)\n", rc, ms, (void *) vm, (void *) env);
    if (rc != JNI_OK || env == NULL) {
        out("[native] VM did not start; see %s\n", a->error_file);
        return NULL;
    }

    /* ---- 4. call the test main ------------------------------------------- */
    jclass cls = (*env)->FindClass(env, a->main_class);
    if (cls == NULL) {
        out("[native] FindClass(%s) failed\n", a->main_class);
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return NULL;
    }
    jmethodID main_id = (*env)->GetStaticMethodID(env, cls, "main", "([Ljava/lang/String;)V");
    if (main_id == NULL) {
        out("[native] no main([Ljava/lang/String;)V\n");
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return NULL;
    }
    jclass string_cls = (*env)->FindClass(env, "java/lang/String");
    jobjectArray empty = (*env)->NewObjectArray(env, 0, string_cls, NULL);
    (*env)->CallStaticVoidMethod(env, cls, main_id, empty);
    if ((*env)->ExceptionCheck(env)) {
        out("[native] test main threw:\n");
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
    } else {
        out("[native] test main returned normally\n");
    }

    /* The AOT cache is written when the VM shuts down, so training runs have to
     * leave through DestroyJavaVM instead of just leaking the VM. */
    if (a->gc && (strcmp(mode, "aotout") == 0 || strcmp(mode, "aotcreate") == 0
                  || strcmp(mode, "aotin") == 0)) {
        jint drc = (*vm)->DestroyJavaVM(vm);
        out("[native] DestroyJavaVM -> %d\n", drc);
    }

    /* Deliberately no DestroyJavaVM: HotSpot blocks there until every
     * non-daemon thread is gone, and a launcher keeps the VM alive anyway. */
    return NULL;
}

JNIEXPORT jstring JNICALL
Java_com_tessera_jvmtest_Native_run(JNIEnv *env, jclass clazz,
                                    jstring jre_home, jstring tmp_dir,
                                    jstring class_path, jstring main_class,
                                    jint heap_mb, jstring gc,
                                    jstring result_file, jstring gc_log,
                                    jstring error_file, jstring log_tag,
                                    jstring agent_jar) {
    (void) clazz;
    (void) log_tag;
    g_len = 0;
    g_out[0] = '\0';

    const char *c_jre = (*env)->GetStringUTFChars(env, jre_home, NULL);
    const char *c_tmp = (*env)->GetStringUTFChars(env, tmp_dir, NULL);
    const char *c_cp = (*env)->GetStringUTFChars(env, class_path, NULL);
    const char *c_main = (*env)->GetStringUTFChars(env, main_class, NULL);
    const char *c_gc = (*env)->GetStringUTFChars(env, gc, NULL);
    const char *c_res = (*env)->GetStringUTFChars(env, result_file, NULL);
    const char *c_gclog = (*env)->GetStringUTFChars(env, gc_log, NULL);
    const char *c_err = (*env)->GetStringUTFChars(env, error_file, NULL);
    const char *c_agent = (*env)->GetStringUTFChars(env, agent_jar, NULL);

    /* Capture the VM's own stderr (crash reports, warnings) into a file. */
    char stderr_path[1024];
    snprintf(stderr_path, sizeof(stderr_path), "%s/vm.stderr", c_tmp);
    int saved_stderr = dup(2);
    FILE *errf = fopen(stderr_path, "w");
    if (errf) {
        dup2(fileno(errf), 2);
    }

    struct run_args a;
    a.jre = c_jre;
    a.tmp = c_tmp;
    a.classpath = c_cp;
    a.main_class = c_main;
    a.heap_mb = (int) heap_mb;
    a.gc = c_gc;
    a.result_file = c_res;
    a.gc_log = c_gclog;
    a.error_file = c_err;
    a.agent_jar = c_agent;

    LOGI("starting VM: jre=%s heap=%dMB gc=%s", c_jre, (int) heap_mb, c_gc);
    pthread_t tid;
    /* A fresh thread: the primordial thread of a JVM must not already be
     * attached to ART, so CreateJavaVM cannot run on the UI thread. */
    int prc = pthread_create(&tid, NULL, run_vm, &a);
    if (prc != 0) {
        out("[native] pthread_create failed: %d\n", prc);
    } else {
        pthread_join(tid, NULL);
    }

    if (errf) {
        fflush(errf);
        dup2(saved_stderr, 2);
        close(saved_stderr);
        fclose(errf);
        FILE *f = fopen(stderr_path, "r");
        if (f) {
            out("\n=== VM stderr ===\n");
            char line[1024];
            while (fgets(line, sizeof(line), f)) out("%s", line);
            fclose(f);
        }
    }

    (*env)->ReleaseStringUTFChars(env, jre_home, c_jre);
    (*env)->ReleaseStringUTFChars(env, tmp_dir, c_tmp);
    (*env)->ReleaseStringUTFChars(env, class_path, c_cp);
    (*env)->ReleaseStringUTFChars(env, main_class, c_main);
    (*env)->ReleaseStringUTFChars(env, gc, c_gc);
    (*env)->ReleaseStringUTFChars(env, result_file, c_res);
    (*env)->ReleaseStringUTFChars(env, gc_log, c_gclog);
    (*env)->ReleaseStringUTFChars(env, error_file, c_err);
    (*env)->ReleaseStringUTFChars(env, agent_jar, c_agent);

    return (*env)->NewStringUTF(env, g_out);
}
