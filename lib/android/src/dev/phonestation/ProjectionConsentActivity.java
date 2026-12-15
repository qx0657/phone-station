package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.media.projection.MediaProjectionManager;
import android.os.Bundle;
import java.util.UUID;

/** 只弹出系统的投屏确认。取消、超时或会话不符都不开始采集。 */
public final class ProjectionConsentActivity extends Activity {
    private String sessionId = "";
    private UUID instance;
    private boolean claimed;
    private boolean asked;
    private boolean settled;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        sessionId = sessionOf(getIntent());
        ask();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        String next = sessionOf(intent);
        if (!next.equals(sessionId)) {
            sessionId = next;
            asked = false;
        }
        ask();
    }

    private void ask() {
        UUID parsed = ProjectionSessions.parseInstance(getIntent() == null ? null : getIntent().getDataString());
        String id = sessionOf(getIntent());
        UUID live = ProjectionSessions.instanceFor(id);
        if (parsed == null || live == null || !parsed.equals(live)) {
            if (!claimed) {
                finish();
            }
            return;
        }
        if (!ProjectionSessions.claimConsent(id, parsed)) {
            return;
        }
        sessionId = id;
        instance = parsed;
        claimed = true;
        if (!ScreenRoute.sessionOk(sessionId) || ProjectionSessions.stopRequested(sessionId)) {
            settleDenied();
            return;
        }
        if (asked) {
            return;
        }
        MediaProjectionManager manager = getSystemService(MediaProjectionManager.class);
        if (manager == null) {
            settleDenied();
            return;
        }
        asked = true;
        startActivityForResult(manager.createScreenCaptureIntent(), 1);
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        ProjectionHandoff.Request pending = ProjectionHandoff.take(sessionId, instance, System.currentTimeMillis());
        if (ScreenRoute.accepted(result) && pending != null && data != null && !ProjectionSessions.stopRequested(sessionId)) {
            settled = true;
            ProjectionPrompt.hide(this);
            ProjectionCaptureService.begin(this, result, data, pending);
        } else {
            settleDenied();
            return;
        }
        finish();
    }

    @Override
    protected void onDestroy() {
        if (claimed && !settled && isFinishing()) {
            ProjectionHandoff.discard(sessionId, instance);
            ProjectionSessions.denied(sessionId);
            ProjectionPrompt.hide(this);
        }
        super.onDestroy();
    }

    private void settleDenied() {
        settled = true;
        ProjectionHandoff.discard(sessionId, instance);
        ProjectionSessions.denied(sessionId);
        ProjectionPrompt.hide(this);
        finish();
    }

    private static String sessionOf(Intent intent) {
        String value = intent == null ? null : intent.getStringExtra("sessionId");
        return value == null ? "" : value;
    }
}
