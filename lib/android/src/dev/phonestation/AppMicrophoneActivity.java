package dev.phonestation;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.widget.LinearLayout;

/** 用户在手机上点开始。电脑上的调用不能打开这次收音。 */
public final class AppMicrophoneActivity extends StationActivity {
    private static final int ASK = 41;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        StationChrome ui = new StationChrome(this);
        ui.back("麦克风");
        LinearLayout card = ui.card();
        ui.paragraph(card, "两条路径不要混用。能力页的开关是全局偏好，这一页的停止只结束本轮。");
        ui.paragraph(card, "点开始后，这台手机用自己的权限收音，并经局域网送给已配对的电脑。增强模式仍由电脑上的应用通过无线调试采集。");
        ui.action(card, "开始收音", true, view -> startSharing());
        ui.action(card, "停止", false, view -> AppMicrophoneService.stop(this));
    }

    private void startSharing() {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[] {Manifest.permission.RECORD_AUDIO}, ASK);
            return;
        }
        AppMic.arm();
        AppMicrophoneService.start(this);
    }

    @Override
    public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(request, permissions, results);
        if (request == ASK && results.length > 0 && results[0] == PackageManager.PERMISSION_GRANTED) {
            startSharing();
        }
    }
}
