package com.local.expiry;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;

/** 只切换桌面别名。组件和其他显式入口始终指向 MainActivity。 */
final class LauncherIcons {
    private final PackageManager pm;
    private final ComponentName classic, ocean;
    LauncherIcons(Context c) {
        pm = c.getPackageManager();
        classic = new ComponentName(c,"com.local.expiry.ClassicLauncher");
        ocean = new ComponentName(c,"com.local.expiry.OceanLauncher");
    }
    private void enable(ComponentName name, int state) {
        pm.setComponentEnabledSetting(name, state, PackageManager.DONT_KILL_APP);
    }
    String current() {
        return pm.getComponentEnabledSetting(ocean)==PackageManager.COMPONENT_ENABLED_STATE_ENABLED ? "海蓝日历" : "经典时钟";
    }
    String select(String name) {
        boolean blue = "海蓝日历".equals(name);
        if (!blue && !"经典时钟".equals(name)) throw new IllegalArgumentException();
        ComponentName next = blue ? ocean : classic, old = blue ? classic : ocean;
        int before = pm.getComponentEnabledSetting(next);
        // Android 8–12 逐项切换，先确保至少一个入口可用。
        enable(next, PackageManager.COMPONENT_ENABLED_STATE_ENABLED);
        try {
            enable(old, PackageManager.COMPONENT_ENABLED_STATE_DISABLED);
        } catch (RuntimeException error) {
            if (pm.getComponentEnabledSetting(old) != PackageManager.COMPONENT_ENABLED_STATE_DISABLED)
                enable(next, before);
            throw error;
        }
        return current();
    }
}
