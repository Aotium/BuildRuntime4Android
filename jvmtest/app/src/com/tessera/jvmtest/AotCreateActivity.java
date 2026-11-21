package com.tessera.jvmtest;

/** {@code -XX:AOTMode=create}: writes app.aot, and ends the process on purpose. */
public class AotCreateActivity extends AotActivity {
    @Override
    protected String phase() {
        return "aotcreate";
    }
}
