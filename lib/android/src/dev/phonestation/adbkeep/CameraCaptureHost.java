package dev.phonestation.adbkeep;

import android.content.Context;
import android.hardware.camera2.CameraAccessException;
import android.hardware.camera2.CameraManager;

/** 标准模式的应用内摄像头。安装时不打开镜头。拍照仍要等用户在手机上确认。 */
final class CameraCaptureHost {
    private static Context context;

    private CameraCaptureHost() {}

    static void install(Context value) {
        context = value.getApplicationContext();
    }

    static String[] cameraIds() throws CameraAccessException {
        Context current = context;
        if (current == null) {
            return new String[0];
        }
        CameraManager manager = (CameraManager) current.getSystemService(Context.CAMERA_SERVICE);
        if (manager == null) {
            return new String[0];
        }
        return manager.getCameraIdList();
    }
}
