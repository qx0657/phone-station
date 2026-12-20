package dev.phonestation;

import android.content.Context;
import android.content.pm.PackageManager;
import android.util.Log;

import rikka.shizuku.Shizuku;

/** 手机工位特权通道状态：优先检查内置特权助手，未运行时回退检查 Shizuku。 */
final class ShizukuLink {
    static final String MANAGER = "moe.shizuku.privileged.api";
    private static boolean logged;

    private ShizukuLink() {}

    static PermissionCopy.ShizukuState read(Context context) {
        if (HelperBinderProvider.alive()) {
            return PermissionCopy.ShizukuState.GRANTED;
        }
        return readShizukuOnly(context);
    }

    static PermissionCopy.ShizukuState readShizukuOnly(Context context) {
        if (!installed(context)) {
            return PermissionCopy.ShizukuState.ABSENT;
        }
        try {
            if (!Shizuku.pingBinder()) {
                return PermissionCopy.ShizukuState.STOPPED;
            }
            if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) {
                return PermissionCopy.ShizukuState.DENIED;
            }
        } catch (RuntimeException error) {
            return PermissionCopy.ShizukuState.STOPPED;
        }
        if (!logged) {
            logged = true;
            Log.i(KeeperEngine.TAG, "shizuku uid " + Shizuku.getUid());
        }
        return PermissionCopy.ShizukuState.GRANTED;
    }

    static boolean installed(Context context) {
        try {
            context.getPackageManager().getPackageInfo(MANAGER, 0);
            return true;
        } catch (PackageManager.NameNotFoundException error) {
            return false;
        }
    }
}
