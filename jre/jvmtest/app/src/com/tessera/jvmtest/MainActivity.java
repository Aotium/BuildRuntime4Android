package com.tessera.jvmtest;

import android.app.Activity;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * Feasibility probe for "JDK 28 EA on Android, in-process".
 *
 * On launch it unpacks the min-profile JRE from assets (once), then asks the
 * native side to dlopen libjvm.so, create a JVM on a fresh thread and run the
 * test main. One JVM per process, so the GC mode is chosen on the next launch.
 */
public class MainActivity extends Activity {

    private static final String TAG = "jvmtest";
    private final Handler ui = new Handler(Looper.getMainLooper());
    private TextView out;
    private SharedPreferences prefs;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        prefs = getSharedPreferences("probe", 0);
        String gc = prefs.getString("gc", "serial");
        String fromIntent = getIntent() == null ? null : getIntent().getStringExtra("gc");
        final String mode = fromIntent != null ? fromIntent : gc;
        prefs.edit().putString("gc", "serial").apply(); // the next launch is serial again

        // Debug switch: `--ez touch true` appends one byte to test.jar so the AOT
        // cache (which validates class-path size + mtime) is guaranteed stale.
        if (getIntent() != null && getIntent().getBooleanExtra("touch", false)) {
            File j = new File(getFilesDir(), "test.jar");
            if (j.isFile()) {
                try (java.io.FileOutputStream f = new java.io.FileOutputStream(j, true)) {
                    f.write(0);
                } catch (java.io.IOException ignored) {
                }
            }
        }

        ScrollView scroll = new ScrollView(this);
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(24, 24, 24, 24);
        scroll.addView(col, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        out = new TextView(this);
        out.setTextSize(11);
        out.setTextIsSelectable(true);
        out.setTypeface(android.graphics.Typeface.MONOSPACE);
        col.addView(out, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        Button again = new Button(this);
        again.setText("重新解包并测试");
        again.setOnClickListener(v -> new Thread(this::probe).start());
        col.addView(again);

        Button zgc = new Button(this);
        zgc.setText("下次用 ZGC 启动（会结束进程）");
        zgc.setOnClickListener(v -> {
            prefs.edit().putString("gc", "zgc").apply();
            log("已记录 ZGC，本轮结束后请重新打开应用。");
            ui.postDelayed(() -> android.os.Process.killProcess(android.os.Process.myPid()), 800);
        });
        col.addView(zgc);

        setContentView(scroll);
        log("JvmTest — GC=" + gc + ", ABI=" + android.os.Build.SUPPORTED_ABIS[0]
                + ", SDK=" + android.os.Build.VERSION.SDK_INT);
        new Thread(() -> probe(mode)).start();
    }

    private void probe() {
        probe(prefs.getString("gc", "serial"));
    }

    private void probe(String gc) {
        try {
            File files = getFilesDir();
            File jre = new File(files, "jre");
            File tmp = new File(files, "tmp");
            File jar = new File(files, "test.jar");
            File result = new File(files, "result.txt");
            File gcLog = new File(files, "gc.log");
            File errFile = new File(files, "hs_err.log");
            //noinspection ResultOfMethodCallIgnored
            tmp.mkdirs();

            log("解包 JRE（首次约 80MB，请稍候）…");
            if (!new File(jre, "lib/modules").exists()) {
                deleteTree(jre);
                unzipAsset("jre.zip", jre);
            }
            // Copy only when the payload actually changed: the AOT cache
            // validates every class-path entry by size and timestamp, so
            // rewriting an identical jar invalidates a good cache.
            copyAssetIfChanged("test.jar", jar);
            log("JRE: " + jre + " (" + (dirSize(jre) / 1024 / 1024) + " MB)");
            log("启动 VM（GC=" + gc + "）…");

            if ("aot".equals(gc)) {
                gc = ensureAot(tmp);
            }
            String agent = "";
            if ("agent".equals(gc)) {
                File aj = new File(files, "agent.jar");
                copyAssetIfChanged("agent.jar", aj);
                agent = aj.getAbsolutePath();
                gc = "serial";
            }
            String report = Native.run(
                    jre.getAbsolutePath(), tmp.getAbsolutePath(), jar.getAbsolutePath(),
                    "TestMain", 512, gc,
                    result.getAbsolutePath(), gcLog.getAbsolutePath(),
                    errFile.getAbsolutePath(), TAG, agent);

            log(report == null ? "(native returned null)" : report);
            if (gcLog.exists() && gcLog.length() > 0) {
                log("\n=== gc.log ===\n" + readAll(gcLog, 4000));
            }
            if (errFile.exists()) {
                log("\n=== hs_err.log ===\n" + readAll(errFile, 4000));
            }
            log("完成。报告在 " + result);
        } catch (Throwable e) {
            log("EXCEPTION: " + e);
        }
    }

    private void log(String s) {
        android.util.Log.i(TAG, s);
        ui.post(() -> {
            out.append(s);
            out.append("\n");
        });
    }

    // ---- assets / files ---------------------------------------------------

    private void unzipAsset(String asset, File dest) throws IOException {
        dest.mkdirs();
        try (InputStream raw = getAssets().open(asset);
             ZipInputStream zin = new ZipInputStream(raw)) {
            ZipEntry e;
            byte[] buf = new byte[65536];
            while ((e = zin.getNextEntry()) != null) {
                File f = new File(dest, e.getName());
                if (!f.getCanonicalPath().startsWith(dest.getCanonicalPath())) {
                    throw new IOException("zip slip: " + e.getName());
                }
                if (e.isDirectory()) {
                    f.mkdirs();
                    continue;
                }
                File parent = f.getParentFile();
                if (parent != null) parent.mkdirs();
                try (FileOutputStream fos = new FileOutputStream(f)) {
                    int n;
                    while ((n = zin.read(buf)) > 0) fos.write(buf, 0, n);
                }
                if (e.getName().endsWith(".so") || e.getName().equals("java")) {
                    //noinspection ResultOfMethodCallIgnored
                    f.setExecutable(true);
                }
            }
        }
    }

    /**
     * JDK 28 AOT is three steps: record (.config), create (.aot), replay.
     * Both helper steps run in their own manifest-declared process, because a
     * JVM can only be created once per process and the create step exits its
     * process on purpose. Returns the mode the main process should run with.
     */
    private String ensureAot(File tmp) throws InterruptedException {
        File conf = new File(tmp, "app.aot.config");
        File cache = new File(tmp, "app.aot");

        if (!conf.exists()) {
            log("AOT 1/3 record：在 :aotrecord 进程里训练（约 20 s）…");
            long start = System.currentTimeMillis();
            runAotPhase(AotRecordActivity.class, conf, 180000);
            log("AOT record 完成，config=" + conf.length() + " B，用时 "
                    + (System.currentTimeMillis() - start) + " ms");
        }
        if (conf.exists() && !cache.exists()) {
            log("AOT 2/3 create：在 :aotcreate 进程里生成缓存（该进程会自行退出）…");
            long start = System.currentTimeMillis();
            runAotPhase(AotCreateActivity.class, cache, 180000);
            log("AOT create 完成，cache=" + cache.length() + " B，用时 "
                    + (System.currentTimeMillis() - start) + " ms");
        }
        boolean ok = conf.exists() && cache.exists();
        log("AOT 3/3 replay：" + (ok ? "缓存就绪，本进程回放" : "缓存未生成，退回普通启动")
                + "（config=" + conf.length() + " B, cache=" + cache.length() + " B）");
        return ok ? "aotin" : "serial";
    }

    private void runAotPhase(Class<?> activity, File waitFor, long timeoutMs)
            throws InterruptedException {
        android.content.Intent intent = new android.content.Intent(this, activity);
        intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK);
        startActivity(intent);
        long deadline = System.currentTimeMillis() + timeoutMs;
        while (System.currentTimeMillis() < deadline) {
            if (waitFor.exists() && waitFor.length() > 0) return;
            Thread.sleep(250);
        }
        log("等待 " + waitFor.getName() + " 超时（" + timeoutMs + " ms）");
    }

    private void copyAssetIfChanged(String asset, File dest) throws IOException {
        long assetSize = -1;
        try (InputStream probe = getAssets().open(asset)) {
            assetSize = probe.available();
        } catch (IOException ignored) {
        }
        if (dest.isFile() && dest.length() == assetSize) return;
        copyAsset(asset, dest);
    }

    private void copyAsset(String asset, File dest) throws IOException {
        try (InputStream in = getAssets().open(asset);
             FileOutputStream fos = new FileOutputStream(dest)) {
            byte[] buf = new byte[65536];
            int n;
            while ((n = in.read(buf)) > 0) fos.write(buf, 0, n);
        }
    }

    private static long dirSize(File f) {
        if (f.isFile()) return f.length();
        File[] kids = f.listFiles();
        if (kids == null) return 0;
        long sum = 0;
        for (File k : kids) sum += dirSize(k);
        return sum;
    }

    private static void deleteTree(File f) {
        if (f.isDirectory()) {
            File[] kids = f.listFiles();
            if (kids != null) for (File k : kids) deleteTree(k);
        }
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }

    private static String readAll(File f, int max) throws IOException {
        byte[] data = new byte[max];
        try (InputStream in = new java.io.FileInputStream(f)) {
            int n = in.read(data);
            return n <= 0 ? "" : new String(data, 0, n, "UTF-8");
        }
    }
}
