package com.tessera.jvmtest;

/** {@code -XX:AOTCacheOutput=…}: writes app.aot.config, then exits. */
public class AotRecordActivity extends AotActivity {
    @Override
    protected String phase() {
        return "aotout";
    }
}
