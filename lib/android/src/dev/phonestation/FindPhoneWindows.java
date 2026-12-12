package dev.phonestation;

import android.app.KeyguardManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.res.Configuration;
import android.graphics.Insets;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.DisplayMetrics;
import android.util.Log;
import android.view.ContextThemeWrapper;
import android.view.Display;
import android.view.Gravity;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.widget.FrameLayout;
import java.lang.ref.WeakReference;

/** Routes the current alarm's stop card without starting an Activity or taking input focus. */
final class FindPhoneWindows {
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final int OVERLAY = WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY;
    private static WeakReference<StationActivity> resumed = new WeakReference<>(null);
    private static FindPhoneWindows current;

    private final Context app;
    private final FindPhoneSession session;
    private final PowerManager power;
    private final KeyguardManager keyguard;
    private final Runnable refresh = this::render;
    private FindPhoneCard card;
    private StationActivity pageOwner;
    private WindowManager overlays;
    private Context overlayContext;
    private boolean overlayRejected;
    private boolean entered;
    private boolean watching;
    private final BroadcastReceiver screen = new BroadcastReceiver() {
        @Override public void onReceive(Context context, Intent intent) {
            String action = intent.getAction();
            if (Intent.ACTION_SCREEN_OFF.equals(action) || Intent.ACTION_CONFIGURATION_CHANGED.equals(action)) {
                detach(false);
            }
            schedule(0);
        }
    };

    static boolean show(Context context, FindPhoneSession session) {
        current = new FindPhoneWindows(context.getApplicationContext(), session);
        current.watchScreen();
        current.render();
        return current.card != null;
    }

    static void hide() {
        FindPhoneWindows windows = current;
        if (windows == null) { return; }
        current = null;
        MAIN.removeCallbacks(windows.refresh);
        if (windows.watching) { windows.app.unregisterReceiver(windows.screen); }
        windows.detach(true);
    }

    static void resumed(StationActivity activity) {
        resumed = new WeakReference<>(activity);
        if (current != null) { current.schedule(0); }
    }

    static void paused(StationActivity activity) {
        if (resumed.get() != activity) { return; }
        resumed.clear();
        if (current == null) { return; }
        if (current.pageOwner == activity) { current.detach(false); }
        // Give the next in-app page a chance to resume before adding a cross-app window.
        current.schedule(100);
    }

    private FindPhoneWindows(Context app, FindPhoneSession session) {
        this.app = app;
        this.session = session;
        power = app.getSystemService(PowerManager.class);
        keyguard = app.getSystemService(KeyguardManager.class);
    }

    private void watchScreen() {
        IntentFilter filter = new IntentFilter(Intent.ACTION_SCREEN_OFF);
        filter.addAction(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_USER_PRESENT);
        filter.addAction(Intent.ACTION_CONFIGURATION_CHANGED);
        try {
            if (Build.VERSION.SDK_INT >= 33) { app.registerReceiver(screen, filter, Context.RECEIVER_NOT_EXPORTED); }
            else { app.registerReceiver(screen, filter); }
            watching = true;
        } catch (SecurityException error) {
            Log.w("FindPhone", "Screen broadcasts unavailable; checking screen state with the countdown", error);
        }
    }

    private void schedule(long delay) {
        MAIN.removeCallbacks(refresh);
        if (current == this) { MAIN.postDelayed(refresh, delay); }
    }

    private void render() {
        long remaining = session.remaining(SystemClock.elapsedRealtime());
        if (remaining == 0) { detach(false); return; }
        int seconds = FindPhoneSession.displaySeconds(remaining);
        StationActivity page = resumed.get();
        if (power == null || !power.isInteractive() || keyguard == null || keyguard.isKeyguardLocked()) {
            detach(false);
        } else if (page != null && !page.isFinishing() && !page.isDestroyed()) {
            if (page != pageOwner) { attachPage(page, seconds); }
        } else if (!overlayRejected && Settings.canDrawOverlays(app)) {
            if (overlays == null) { attachOverlay(seconds); }
        } else {
            detach(false);
        }
        if (card != null) { card.remaining(seconds); }
        schedule(remaining - (seconds - 1) * 1_000L);
    }

    private void attachPage(StationActivity activity, int seconds) {
        detach(false);
        FrameLayout content = activity.pageContent();
        if (content == null) { return; }

        FindPhoneCard next = stopCard(activity, seconds);
        FrameLayout.LayoutParams position = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        int side = next.dp(FindPhoneCard.SIDE);
        position.setMarginStart(side);
        position.setMarginEnd(side);
        position.bottomMargin = next.dp(FindPhoneCard.BOTTOM);
        content.addView(next, position);
        pageOwner = activity;
        shown(next);
    }

    private void attachOverlay(int seconds) {
        detach(false);
        try {
            if (overlayContext == null) {
                Display display = app.getSystemService(DisplayManager.class).getDisplay(Display.DEFAULT_DISPLAY);
                if (display == null) { return; }
                Context displayContext = app.createDisplayContext(display);
                overlayContext = Build.VERSION.SDK_INT >= 30 ? displayContext.createWindowContext(OVERLAY, null) : displayContext;
            }
            WindowManager manager = overlayContext.getSystemService(WindowManager.class);
            Context appearance = StationAppearance.wrap(overlayContext);
            boolean dark = (appearance.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                    == Configuration.UI_MODE_NIGHT_YES;
            FindPhoneCard next = stopCard(new ContextThemeWrapper(appearance,
                    dark ? R.style.Theme_PhoneStation_Dark : R.style.Theme_PhoneStation_Light), seconds);
            int safeWidth = displayWidth(manager);
            int width = Math.min(next.dp(FindPhoneCard.MAX_WIDTH), safeWidth - next.dp(FindPhoneCard.SIDE) * 2);
            if (width <= 0) { return; }
            WindowManager.LayoutParams params = new WindowManager.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT,
                    OVERLAY, WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                            | WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM, PixelFormat.TRANSLUCENT);
            params.gravity = Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL;
            params.y = next.dp(FindPhoneCard.BOTTOM);
            params.setTitle(StationText.translate("找手机"));
            if (Build.VERSION.SDK_INT >= 30) {
                params.setFitInsetsTypes(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
            }
            manager.addView(next, params);
            overlays = manager;
            shown(next);
        } catch (WindowManager.BadTokenException | WindowManager.InvalidDisplayException | SecurityException | IllegalArgumentException error) {
            overlayRejected = true;
            Log.w("FindPhone", "Stop overlay unavailable; notification remains active", error);
        }
    }

    private static int displayWidth(WindowManager manager) {
        if (Build.VERSION.SDK_INT >= 30) {
            android.view.WindowMetrics metrics = manager.getCurrentWindowMetrics();
            Insets safe = metrics.getWindowInsets().getInsetsIgnoringVisibility(WindowInsets.Type.systemBars()
                    | WindowInsets.Type.displayCutout());
            return metrics.getBounds().width() - safe.left - safe.right;
        }
        DisplayMetrics metrics = new DisplayMetrics();
        manager.getDefaultDisplay().getMetrics(metrics);
        return metrics.widthPixels;
    }

    private FindPhoneCard stopCard(Context context, int seconds) {
        FindPhoneCard next = new FindPhoneCard(context, () -> FindPhone.stopFromSurface(app, session.stopAction));
        next.remaining(seconds);
        return next;
    }

    private void shown(FindPhoneCard view) {
        card = view;
        if (!entered) { view.enter(); entered = true; }
    }

    private void detach(boolean animate) {
        FindPhoneCard oldCard = card;
        WindowManager oldOverlays = overlays;
        card = null;
        pageOwner = null;
        overlays = null;
        if (oldOverlays != null) {
            try { oldOverlays.removeViewImmediate(oldCard); }
            catch (IllegalArgumentException ignored) { /* Already removed by the window manager. */ }
        } else if (oldCard != null && oldCard.getParent() instanceof ViewGroup parent) {
            if (animate) { oldCard.exit(() -> parent.removeView(oldCard)); }
            else { parent.removeView(oldCard); }
        }
    }
}
