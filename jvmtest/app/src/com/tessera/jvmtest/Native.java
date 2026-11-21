package com.tessera.jvmtest;

/**
 * The only bridge to native code: everything else (dlopen order, JNI_CreateJavaVM,
 * the Java main call) happens in jvmtest.c on a fresh pthread, exactly like a
 * real launcher would have to do it.
 */
public final class Native {
    static {
        System.loadLibrary("jvmtest");
    }

    private Native() {}

    /**
     * Creates one JVM in this process and runs the test main. Must be called at
     * most once per process (a JVM cannot be created twice).
     *
     * @return the JRE-side test report, or the reason the VM never started
     */
    public static native String run(
            String jreHome,
            String tmpDir,
            String classPath,
            String mainClass,
            int heapMb,
            String gc,
            String resultFile,
            String gcLogFile,
            String errorFile,
            String logTag,
            String agentJar);
}
