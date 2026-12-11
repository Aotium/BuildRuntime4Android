import java.lang.instrument.Instrumentation;

/**
 * Minimal java agent: Tessera ships three of these (legacy applet renamer,
 * fastmenu, AOT preloader), so the demo proves -javaagent works on the Android
 * JVM at all.
 */
public final class Agent {
    public static void premain(String args, Instrumentation inst) {
        System.setProperty("tessera.agent.ran", "yes:" + (inst != null));
        System.err.println("[agent] premain ran, instrumentation=" + (inst != null));
    }
}
