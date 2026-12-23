package com.techmonkey.bottledlight;

import java.lang.reflect.Method;
import net.fabricmc.loader.api.FabricLoader;

/** Asks Iris, when it is installed, whether a shader pack is on. Iris stays optional. */
final class ShaderPackCheck {
    private static Object iris;
    private static Method inUse;

    static {
        if (FabricLoader.getInstance().isModLoaded("iris")) {
            try {
                Class<?> api = Class.forName("net.irisshaders.iris.api.v0.IrisApi");
                iris = api.getMethod("getInstance").invoke(null);
                inUse = api.getMethod("isShaderPackInUse");
            } catch (ReflectiveOperationException | LinkageError e) {
                System.out.println("[bottledlight] Could not reach Iris: " + e);
            }
        }
    }

    private ShaderPackCheck() {
    }

    static boolean inUse() {
        if (inUse == null) return false;
        try {
            return (boolean) inUse.invoke(iris);
        } catch (ReflectiveOperationException e) {
            inUse = null;
            return false;
        }
    }
}
