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
                // JDK 28 AOT is three steps: record (.config), create (.aot),
                // replay. AOTCacheOutput alone only writes the configuration.
                File conf = new File(tmp, "app.aot.config");
                File cache = new File(tmp, "app.aot");
                if (!conf.exists()) gc = "aotout";
                else if (!cache.exists()) gc = "aotcreate";
                else gc = "aotin";
                log("AOT 阶段：" + gc + "（config=" + conf.length() + "B, cache="
                        + cache.length() + "B）");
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
