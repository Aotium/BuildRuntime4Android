package com.tessera.jvmtest;

import android.app.Activity;
import android.os.Bundle;

import java.io.File;

/**
 * Runs one AOT phase in a throwaway process.
 *
 * Two reasons this cannot live in the main process:
 *  - a JVM can only be created once per process, and both the record and the
 *    create phase need a VM of their own;
 *  - {@code -XX:AOTMode=create} exits the process when it is done (like
 *    {@code -Xshare:dump}), so its host process must be disposable.
 *
 * The two subclasses exist because the manifest needs a distinct activity name
 * per {@code android:process}; that is the Android equivalent of "fork a helper"
 * which a real launcher needs here.
 */
public abstract class AotActivity extends Activity {

    /** The native gc/mode name: "aotout" (record) or "aotcreate". */
    protected abstract String phase();

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        final String phase = phase();
        new Thread(() -> {
            try {
                File files = getFilesDir();
                File jre = new File(files, "jre");
                File tmp = new File(files, "tmp");
                File jar = new File(files, "test.jar");
                File out = new File(files, "aot-" + phase + ".txt");
                //noinspection ResultOfMethodCallIgnored
                tmp.mkdirs();
                String report = Native.run(
                        jre.getAbsolutePath(), tmp.getAbsolutePath(), jar.getAbsolutePath(),
                        "TestMain", 512, phase,
                        out.getAbsolutePath(),
                        new File(files, "aot-" + phase + ".gc.log").getAbsolutePath(),
                        new File(files, "aot-" + phase + ".hs_err.log").getAbsolutePath(),
                        "jvmtest", "");
                android.util.Log.i("jvmtest", "=== AOT phase " + phase + " ===\n" + report);
            } catch (Throwable t) {
                android.util.Log.e("jvmtest", "AOT phase " + phase + " failed", t);
            }
            // record returns from DestroyJavaVM; create usually exits the process
            // inside the VM, so this is only a fallback.
            finish();
            android.os.Process.killProcess(android.os.Process.myPid());
        }, "aot-" + phase).start();
    }
}
