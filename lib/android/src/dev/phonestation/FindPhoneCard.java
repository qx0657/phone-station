package dev.phonestation;

import android.animation.ValueAnimator;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.DynamicDrawableSpan;
import android.text.style.ImageSpan;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.animation.DecelerateInterpolator;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/** The same non-modal stop control in the app window and in an authorized system overlay. */
final class FindPhoneCard extends LinearLayout {
    static final int SIDE = StationChrome.Metrics.pagePad;
    static final int BOTTOM = StationChrome.Metrics.cardPad;
    static final int MAX_WIDTH = 480;
    private final TextView countdown;
    private final Button stop;
    private int displayed = -1;
    private boolean leaving;

    FindPhoneCard(Context context, Runnable stopRinging) {
        super(context);
        int surface = context.getColor(R.color.card);
        int primary = context.getColor(R.color.held);
        int onPrimary = context.getColor(R.color.on_held);
        int inset = dp(StationChrome.Metrics.cardPad);
        setOrientation(VERTICAL);
        setPadding(inset, inset, inset, inset);
        setBackground(shape(Color.argb(235, Color.red(surface), Color.green(surface), Color.blue(surface)),
                StationChrome.Metrics.cardRadius));
        setElevation(dp(8));
        setAccessibilityPaneTitle(StationText.translate("找手机"));

        LinearLayout heading = new LinearLayout(context);
        heading.setGravity(Gravity.CENTER_VERTICAL);
        FrameLayout badge = new FrameLayout(context);
        badge.setBackground(shape(context.getColor(R.color.well), StationChrome.Metrics.chipRadius));
        badge.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        ImageView glyph = new ImageView(context);
        glyph.setImageResource(R.drawable.ic_find_phone);
        glyph.setImageTintList(ColorStateList.valueOf(primary));
        badge.addView(glyph, new FrameLayout.LayoutParams(dp(24), dp(24), Gravity.CENTER));
        LayoutParams badgeSize = new LayoutParams(dp(44), dp(44));
        badgeSize.setMarginEnd(dp(12));
        heading.addView(badge, badgeSize);

        LinearLayout copy = new LinearLayout(context);
        copy.setOrientation(VERTICAL);
        TextView title = label(StationChrome.Metrics.titleSp, context.getColor(R.color.note_text));
        title.setText(StationText.translate("正在响铃找手机"));
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        title.setAccessibilityHeading(true);
        copy.addView(title);
        countdown = label(StationChrome.Metrics.captionSp, context.getColor(R.color.muted));
        countdown.setFontFeatureSettings("tnum");
        LayoutParams countdownSize = new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT);
        countdownSize.topMargin = dp(4);
        copy.addView(countdown, countdownSize);
        heading.addView(copy, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1));
        addView(heading, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        stop = new Button(context);
        String stopLabel = StationText.translate("停止响铃");
        SpannableString buttonText = new SpannableString("\uFFFC  " + stopLabel);
        GradientDrawable stopMark = shape(onPrimary, 2);
        stopMark.setBounds(0, 0, dp(11), dp(11));
        buttonText.setSpan(new ImageSpan(stopMark, DynamicDrawableSpan.ALIGN_CENTER), 0, 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        stop.setText(buttonText);
        stop.setContentDescription(stopLabel);
        stop.setAllCaps(false);
        stop.setTextSize(StationChrome.Metrics.bodySp);
        stop.setTextColor(onPrimary);
        stop.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        stop.setGravity(Gravity.CENTER);
        stop.setPadding(dp(12), dp(10), dp(12), dp(10));
        stop.setMinimumHeight(dp(StationChrome.Metrics.rowMin));
        stop.setMinHeight(dp(StationChrome.Metrics.rowMin));
        stop.setStateListAnimator(null);
        stop.setBackgroundTintList(null);
        stop.setBackground(new RippleDrawable(ColorStateList.valueOf((onPrimary & 0x00ffffff) | 0x33000000),
                shape(primary, StationChrome.Metrics.controlRadius), shape(Color.WHITE, StationChrome.Metrics.controlRadius)));
        stop.setOnClickListener(view -> stopRinging.run());
        LayoutParams action = new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT);
        action.topMargin = dp(StationChrome.Metrics.cardGap);
        addView(stop, action);
    }

    @Override protected void onMeasure(int width, int height) {
        if (MeasureSpec.getMode(width) == MeasureSpec.AT_MOST) {
            width = MeasureSpec.makeMeasureSpec(Math.min(dp(MAX_WIDTH), MeasureSpec.getSize(width)), MeasureSpec.EXACTLY);
        }
        super.onMeasure(width, height);
    }

    @Override public boolean dispatchTouchEvent(MotionEvent event) {
        return !leaving && super.dispatchTouchEvent(event);
    }

    // Consume taps inside the card's empty space without giving it an accessibility click action.
    @Override public boolean onTouchEvent(MotionEvent event) { return true; }

    void remaining(int seconds) {
        if (seconds == displayed) { return; }
        displayed = seconds;
        countdown.setText(StationText.translate(seconds + " 秒后自动停止"));
    }

    void enter() {
        if (!ValueAnimator.areAnimatorsEnabled()) { return; }
        setAlpha(0);
        setTranslationY(dp(7));
        animate().alpha(1).translationY(0).setDuration(180).setInterpolator(new DecelerateInterpolator()).start();
    }

    void exit(Runnable remove) {
        if (!isLaidOut() || !ValueAnimator.areAnimatorsEnabled()) { remove.run(); return; }
        leaving = true;
        stop.setEnabled(false);
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        animate().cancel();
        animate().alpha(0).translationY(dp(4)).setDuration(110)
                .setInterpolator(new DecelerateInterpolator()).withEndAction(remove).start();
    }

    private TextView label(int size, int color) {
        TextView text = new TextView(getContext());
        text.setIncludeFontPadding(false);
        text.setTextSize(size);
        text.setTextColor(color);
        return text;
    }

    private GradientDrawable shape(int color, int radius) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setColor(color);
        drawable.setCornerRadius(dp(radius));
        return drawable;
    }

    int dp(float value) { return Math.round(value * getResources().getDisplayMetrics().density); }
}
