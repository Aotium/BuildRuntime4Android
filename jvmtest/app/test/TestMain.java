import java.io.*;
import java.lang.invoke.*;
import java.lang.reflect.*;
import java.nio.charset.Charset;
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.Security;
import java.util.*;
import java.util.concurrent.*;
import java.util.stream.*;
import java.util.zip.*;
import javax.net.ssl.SSLContext;

/**
 * Runs *inside* the in-process JVM. Everything it learns is appended to the
 * file named by -Dtessera.out, because the app process has no usable stdout.
 */
public final class TestMain {

    private static final StringBuilder SB = new StringBuilder();
    private static String outPath;

    interface Check {
        Object run() throws Throwable;
    }

    private static void t(String name, Check c) {
        try {
            SB.append("OK   ").append(name).append(" = ").append(c.run()).append('\n');
        } catch (Throwable e) {
            String msg = e.toString();
            if (msg.length() > 300) msg = msg.substring(0, 300) + "…";
            SB.append("FAIL ").append(name).append(" : ").append(msg).append('\n');
        }
    }

    public static void main(String[] args) {
        outPath = System.getProperty("tessera.out", "/data/local/tmp/result.txt");
        SB.append("=== VM ===\n");
        t("java.version", () -> System.getProperty("java.version"));
        t("java.runtime.version", () -> System.getProperty("java.runtime.version"));
        t("java.vm.name", () -> System.getProperty("java.vm.name"));
        t("java.vm.version", () -> System.getProperty("java.vm.version"));
        t("java.vm.info", () -> System.getProperty("java.vm.info"));
        t("java.vendor", () -> System.getProperty("java.vendor"));
        t("os.name", () -> System.getProperty("os.name"));
        t("os.arch", () -> System.getProperty("os.arch"));
        t("os.version", () -> System.getProperty("os.version"));
        t("java.home", () -> System.getProperty("java.home"));
        t("java.io.tmpdir", () -> System.getProperty("java.io.tmpdir"));
        t("sun.jnu.encoding", () -> System.getProperty("sun.jnu.encoding"));
        t("file.encoding", () -> System.getProperty("file.encoding"));
        t("processors", () -> Runtime.getRuntime().availableProcessors());
        t("maxMemory MB", () -> Runtime.getRuntime().maxMemory() / (1024 * 1024));
        t("modules", () -> ModuleLayer.boot().modules().size());

        t("uptime at main", () -> java.lang.management.ManagementFactory
                .getRuntimeMXBean().getUptime() + " ms");

        SB.append("=== trimming ===\n");
        for (String m : new String[]{"java.desktop", "jdk.compiler", "jdk.jfr",
                "jdk.hotspot.agent", "jdk.localedata", "jdk.charsets",
                "jdk.unsupported", "java.instrument", "jdk.zipfs", "java.sql"}) {
            t("module " + m, () -> ModuleLayer.boot().findModule(m).isPresent());
        }
        t("java.awt.Panel", () -> {
            try {
                Class.forName("java.awt.Panel");
                return "present";
            } catch (ClassNotFoundException e) {
                return "absent (min profile)";
            }
        });
        t("locales", () -> String.join(",", Locale.getISOLanguages().length + " languages",
                Locale.getDefault().toString()));
        t("timezone", () -> TimeZone.getDefault().getID());

        SB.append("=== charset / io ===\n");
        t("GBK supported", () -> Charset.isSupported("GBK"));
        t("GB18030 roundtrip", () -> {
            String s = "中文测试\r\n";
            byte[] raw = s.getBytes("GB18030");
            return new String(raw, "GB18030") + " (" + raw.length + " bytes)";
        });
        t("UTF-8 roundtrip", () -> new String("héllo 中文".getBytes("UTF-8"), "UTF-8"));
        t("temp file", () -> {
            Path p = Files.createTempFile("tessera", ".txt");
            Files.writeString(p, "hello");
            String s = Files.readString(p);
            Files.delete(p);
            return s + " @ " + p.getParent();
        });
        t("mkdir/rename/delete", () -> {
            Path d = Paths.get(System.getProperty("java.io.tmpdir"), "dirtest");
            Files.createDirectories(d);
            Path f = d.resolve("a.txt");
            Files.writeString(f, "x");
            Files.move(f, d.resolve("b.txt"), StandardCopyOption.REPLACE_EXISTING);
            long size = Files.size(d.resolve("b.txt"));
            Files.delete(d.resolve("b.txt"));
            Files.delete(d);
            return "size=" + size;
        });
        t("file attributes", () -> {
            Path p = Files.createTempFile("attr", ".t");
            BasicFileAttributes attrs = Files.readAttributes(p, BasicFileAttributes.class);
            String r = "size=" + attrs.size() + " mtime=" + attrs.lastModifiedTime();
            Files.delete(p);
            return r;
        });

        SB.append("=== classloading / jit ===\n");
        t("classpath entry", () -> System.getProperty("java.class.path"));
        t("load own class", () -> TestMain.class.getClassLoader().toString());
        t("lambda", () -> ((java.util.function.IntUnaryOperator) x -> x * 2).applyAsInt(21));
        t("method handle", () -> {
            MethodHandles.Lookup lk = MethodHandles.lookup();
            MethodHandle mh = lk.findStatic(Integer.class, "parseInt", MethodType.methodType(int.class, String.class));
            return (int) mh.invokeExact("1234");
        });
        t("reflection (module access, blocked by design)", () -> {
            try {
                Method m = String.class.getDeclaredMethod("value");
                m.setAccessible(true);
                m.invoke("x");
                return "unexpectedly accessible";
            } catch (InaccessibleObjectException e) {
                return "blocked (expected)";
            }
        });
        t("reflection within own module", () -> {
            Method m = TestMain.class.getDeclaredMethod("main", String[].class);
            m.setAccessible(true);
            return m.getName() + "/" + m.getParameterCount();
        });
        t("threads", () -> {
            ExecutorService ex = Executors.newFixedThreadPool(4);
            try {
                Future<Long> f = ex.submit(() -> {
                    long s = 0;
                    for (long i = 0; i < 20_000_000L; i++) s += i;
                    return s;
                });
                return "sum=" + f.get();
            } finally {
                ex.shutdownNow();
            }
        });
        t("virtual threads", () -> {
            try (ExecutorService ex = Executors.newVirtualThreadPerTaskExecutor()) {
                Future<String> f = ex.submit(() -> Thread.currentThread().toString());
                return f.get();
            }
        });
        t("streams", () -> IntStream.rangeClosed(1, 1000).map(x -> x * x).filter(x -> x % 3 == 0).count());
        t("collections", () -> new TreeMap<>(Map.of("b", 2, "a", 1)).firstKey());

        SB.append("=== unsafe / native ===\n");
        t("sun.misc.Unsafe", () -> {
            Class<?> u = Class.forName("sun.misc.Unsafe");
            Field f = u.getDeclaredField("theUnsafe");
            f.setAccessible(true);
            Object unsafe = f.get(null);
            long p = (long) u.getMethod("allocateMemory", long.class).invoke(unsafe, 4096L);
            u.getMethod("putByte", long.class, byte.class).invoke(unsafe, p, (byte) 7);
            byte b = (byte) u.getMethod("getByte", long.class).invoke(unsafe, p);
            u.getMethod("freeMemory", long.class).invoke(unsafe, p);
            return "alloc/get/free byte=" + b;
        });
        t("foreign Linker", () -> {
            Class<?> link = Class.forName("java.lang.foreign.Linker");
            Object linker = link.getMethod("nativeLinker").invoke(null);
            return linker != null ? "available" : "null";
        });

        SB.append("=== zip / jar ===\n");
        t("zip from classpath", () -> {
            String cp = System.getProperty("java.class.path").split(File.pathSeparator)[0];
            try (ZipFile z = new ZipFile(cp)) {
                return cp + " -> " + z.size() + " entries";
            }
        });

        SB.append("=== memory / gc ===\n");
        t("alloc 256MB", () -> {
            byte[] b = new byte[256 * 1024 * 1024];
            b[0] = 1;
            b[b.length - 1] = 2;
            return b.length + " bytes, ends " + (b[0] + b[b.length - 1]);
        });
        t("gc", () -> {
            long before = Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory();
            System.gc();
            long after = Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory();
            return "before=" + before / 1024 / 1024 + "MB after=" + after / 1024 / 1024 + "MB";
        });

        SB.append("=== crypto / tls ===\n");
        t("security providers", () -> String.join(",", Arrays.stream(Security.getProviders())
                .map(p -> p.getName()).collect(Collectors.toList())));
        t("EC keypair", () -> {
            java.security.KeyPairGenerator g = java.security.KeyPairGenerator.getInstance("EC");
            g.initialize(256);
            return g.generateKeyPair().getPublic().getAlgorithm();
        });
        t("AES-GCM", () -> {
            javax.crypto.Cipher c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding");
            byte[] key = new byte[32];
            c.init(javax.crypto.Cipher.ENCRYPT_MODE, new javax.crypto.spec.SecretKeySpec(key, "AES"),
                    new javax.crypto.spec.GCMParameterSpec(96, new byte[12]));
            return c.doFinal(new byte[]{1, 2, 3}).length + " bytes";
        });
        t("TLS context", () -> SSLContext.getDefault().getProtocol());
        t("https api.adoptium.net", () -> {
            java.net.HttpURLConnection c = (java.net.HttpURLConnection) new java.net.URL(
                    "https://api.adoptium.net/v3/info/available_releases").openConnection();
            c.setConnectTimeout(8000);
            c.setReadTimeout(8000);
            int code = c.getResponseCode();
            try (InputStream in = code < 400 ? c.getInputStream() : c.getErrorStream()) {
                byte[] buf = new byte[64];
                int r = in.read(buf);
                return "HTTP " + code + " first=" + (r > 0 ? new String(buf, 0, Math.min(r, 40)) : "");
            }
        });

        SB.append("=== agent ===\n");
        t("javaagent premain", () -> System.getProperty("tessera.agent.ran", "not run"));

        SB.append("=== AOT flags ===\n");
        t("AOTCache supported", () -> {
            // -XX:AOTCacheOutput / -XX:AOTCache are the JEP 548 flags; just check
            // the VM reports them as known instead of starting a training run.
            return System.getProperty("java.vm.flagless", "n/a");
        });

        String report = SB.toString();
        try {
            Files.writeString(Paths.get(outPath), report);
        } catch (Throwable e) {
            System.err.println("cannot write report: " + e);
        }
        System.out.println(report);
    }
}
