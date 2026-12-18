package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.media.projection.MediaProjectionManager;
import android.os.Bundle;
import java.util.UUID;

/** 只弹出系统的投屏确认。取消、超时或会话不符都不开始采集。 */
public final class ProjectionConsentActivity extends Activity {
    private static final int STREAM = 1;
    private static final int STILL = 2;

    private String sessionId = "";
    private UUID instance;
    private String stillRequest = "";
    private UUID stillInstance;
    private boolean stillMode;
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
        if (claimed && !settled && stillIntent(intent) != stillMode) {
            return;
        }
        setIntent(intent);
        String next = sessionOf(intent);
        if (!next.equals(sessionId) || stillIntent(intent) != stillMode) {
            asked = false;
        }
        sessionId = next;
        ask();
    }

    private void ask() {
        stillMode = stillIntent(getIntent());
        if (stillMode) {
            askStill();
        } else {
            askStream();
        }
    }

    private void askStream() {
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
        startActivityForResult(manager.createScreenCaptureIntent(), STREAM);
    }

    private void askStill() {
        UUID parsed = ProjectionSessions.parseInstance(getIntent() == null ? null : getIntent().getDataString());
        String requestId = requestOf(getIntent());
        if (parsed == null || !StillConsent.claim(requestId, parsed, System.currentTimeMillis())) {
            if (!claimed) {
                finish();
            }
            return;
        }
        stillRequest = requestId;
        stillInstance = parsed;
        claimed = true;
        if (asked) {
            return;
        }
        MediaProjectionManager manager = getSystemService(MediaProjectionManager.class);
        if (manager == null) {
            settled = true;
            StillConsent.deny(stillRequest, stillInstance, "没有允许这次截图");
            ProjectionPrompt.hideStill(this);
            finish();
            return;
        }
        asked = true;
        startActivityForResult(manager.createScreenCaptureIntent(), STILL);
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        if (request == STILL || stillMode) {
            boolean started = StillConsent.begin(stillRequest, stillInstance, result, data != null, System.currentTimeMillis());
            settled = true;
            ProjectionPrompt.hideStill(this);
            if (started) {
                ProjectionStillService.begin(this, result, data, stillRequest, stillInstance);
            }
            finish();
            return;
        }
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
            if (stillMode) {
                StillConsent.deny(stillRequest, stillInstance, "没有允许这次截图");
                ProjectionPrompt.hideStill(this);
            } else {
                ProjectionHandoff.discard(sessionId, instance);
                ProjectionSessions.denied(sessionId);
                ProjectionPrompt.hide(this);
            }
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

    private static boolean stillIntent(Intent intent) {
        return intent != null && "still".equals(intent.getStringExtra("mode"));
    }

    private static String sessionOf(Intent intent) {
        String value = intent == null ? null : intent.getStringExtra("sessionId");
        return value == null ? "" : value;
    }

    private static String requestOf(Intent intent) {
        String value = intent == null ? null : intent.getStringExtra("requestId");
        return value == null ? "" : value;
    }
}
