package dev.phonestation.adbkeep;

import android.content.ComponentName;
import android.content.Context;
import android.graphics.drawable.Icon;
import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.widget.Toast;

/** Quick Settings tile for the same master switch as the home Pause / Resume action. */
public final class StationTileService extends TileService {
    private static volatile boolean saving;
    private final Handler handler = new Handler(Looper.getMainLooper());

    /** Ask the system to rebind the tile after the master switch changed elsewhere. */
    static void refresh(Context context) {
        try {
            TileService.requestListeningState(context, new ComponentName(context, StationTileService.class));
        } catch (RuntimeException ignored) { /* Tile not added or system refused; next listen renders. */ }
    }

    @Override public void onStartListening() { super.onStartListening(); render(); }

    @Override public void onClick() {
        super.onClick();
        // Resuming re-opens local and remote access, so a locked phone must be unlocked first.
        if (isLocked()) { unlockAndRun(this::toggle); } else { toggle(); }
    }

    private void toggle() {
        if (saving) { return; }
        boolean on = !StationFeatures.master(this);
        saving = true;
        render();
        Context app = getApplicationContext();
        new Thread(() -> {
            String failure = "";
            try {
                if (!StationFeatures.setMaster(app, on)) { failure = "设置未保存，请重试。"; }
            } catch (RuntimeException error) { failure = "设置已保存，请检查功能状态：" + error.getMessage(); }
            final String result = failure;
            handler.post(() -> {
                saving = false;
                render();
                refresh(app);
                if (!result.isEmpty()) { Toast.makeText(app, StationText.translate(result), Toast.LENGTH_LONG).show(); }
            });
        }, "station-tile").start();
    }

    private void render() {
        Tile tile = getQsTile();
        if (tile == null) { return; }
        boolean enabled = StationFeatures.master(this);
        tile.setIcon(Icon.createWithResource(this, R.drawable.ic_stat_station));
        tile.setLabel(StationText.translate("手机工位"));
        tile.setSubtitle(StationText.translate(saving ? "请稍候…" : enabled ? "已开启" : "已暂停"));
        tile.setState(saving ? Tile.STATE_UNAVAILABLE : enabled ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.setContentDescription(StationText.translate(enabled ? "暂停手机工位，保留设置" : "恢复手机工位"));
        tile.updateTile();
    }
}
