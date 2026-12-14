package dev.phonestation;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.content.res.Configuration;
import android.os.Bundle;
import android.widget.FrameLayout;

/** Refresh a returning page after display preferences change, preserving its back stack. */
public abstract class StationActivity extends Activity {
    private String appearance;
    private StationChrome chrome;
    private Bundle chromeState;
    private Dialog dialog;
    private Runnable release;
    @Override protected void attachBaseContext(Context context) { super.attachBaseContext(StationAppearance.wrap(context)); }
    @Override protected void onCreate(Bundle state) {
        appearance = StationAppearance.signature(this);
        chromeState = state;
        boolean dark = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        setTheme(dark ? R.style.Theme_PhoneStation_Dark : R.style.Theme_PhoneStation_Light);
        super.onCreate(state);
    }
    void chrome(StationChrome value) { chrome = value; value.restoreDisplayState(chromeState); }
    void releaseOnDestroy(Runnable value) { release = value; }
    FrameLayout pageContent() { return chrome == null ? null : chrome.page; }
    void trackDialog(Dialog value) {
        if (dialog != null && dialog != value) { dialog.dismiss(); }
        dialog = value;
        value.setOnDismissListener(ignored -> { if (dialog == value) { dialog = null; } });
    }
    @Override protected void onDestroy() {
        Runnable done = release;
        release = null;
        if (done != null) { done.run(); }
        if (dialog != null) { dialog.dismiss(); }
        super.onDestroy();
    }
    @Override protected void onResume() {
        super.onResume();
        if (!StationAppearance.signature(this).equals(appearance)) { recreate(); return; }
        StationNotifications.noteVisible(this);
    }
    @Override protected void onPostResume() {
        super.onPostResume();
        FindPhoneWindows.resumed(this);
    }
    @Override protected void onPause() {
        FindPhoneWindows.paused(this);
        super.onPause();
    }
    @Override protected void onSaveInstanceState(Bundle state) {
        if (chrome != null) { chrome.saveDisplayState(state); }
        super.onSaveInstanceState(state);
    }
}
