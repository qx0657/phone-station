package dev.phonestation;

import android.app.Activity;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.PorterDuff;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.view.WindowInsetsController;
import android.view.WindowInsets;
import android.graphics.Insets;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.ImageButton;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.EditText;
import android.widget.Button;
import android.text.InputType;
import android.view.inputmethod.EditorInfo;

/** 首页和子页共用的页面、卡片和行。间距和字号集中在这里，颜色仍用现有资源。 */
final class StationChrome {
    static final class Metrics {
        static final int pagePad = 18;
        static final int cardGap = 12;
        static final int cardPad = 16;
        static final int dialogPad = 20;
        static final int heroSp = 26;
        static final int pageTitleSp = 22;
        static final int titleSp = 20;
        static final int bodySp = 16;
        static final int captionSp = 14;
        static final int codeSp = 13;
        static final int microSp = 12;
        static final int touch = 48;
        static final int factMin = 48;
        static final int primaryButton = 52;
        static final int rowMin = 56;
        static final int listRowMin = 60;
        static final int tallRowMin = 68;
        static final int cardRadius = 16;
        static final int controlRadius = 12;
        static final int chipRadius = 10;

        private Metrics() {}
    }

    final Activity activity;
    final boolean night;
    final FrameLayout page;
    final LinearLayout column;
    final ScrollView scroll;
    private final LinearLayout tabs;
    private Button[] tabButtons = new Button[0];
    private String[] tabLabels = new String[0];
    private boolean iconTabs;
    private View[] tabRoots = new View[0];
    private ImageView[] tabIcons = new ImageView[0];
    private TextView[] tabCaptions = new TextView[0];
    private GradientDrawable[] tabCapsules = new GradientDrawable[0];
    private LinearLayout actionBar;
    private android.os.Bundle displayState;
    private final java.util.List<Disclosure> disclosures = new java.util.ArrayList<>();
    private final Typeface medium = Typeface.create("sans-serif-medium", Typeface.NORMAL);

    StationChrome(Activity activity) {
        this.activity = activity;
        night = (activity.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        applySystemBars();

        scroll = new ScrollView(activity);
        scroll.setFillViewport(true);
        scroll.setFitsSystemWindows(false);
        scroll.setClipToPadding(true);
        scroll.setBackgroundColor(color(R.color.page));

        column = new LinearLayout(activity);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setClipChildren(false);
        column.setClipToPadding(false);
        int widthDp = activity.getResources().getConfiguration().screenWidthDp;
        int sideDp = Metrics.pagePad;
        if (widthDp > 600) {
            sideDp = Math.max(sideDp, (widthDp - 600) / 2);
        }
        int pad = dp(sideDp);
        column.setPadding(pad, dp(8), pad, dp(28));
        scroll.addView(column, new ScrollView.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT));
        LinearLayout root = new LinearLayout(activity);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(color(R.color.page));
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            if (Build.VERSION.SDK_INT >= 30) {
                Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                Insets keyboard = insets.getInsets(WindowInsets.Type.ime());
                view.setPadding(bars.left, bars.top, bars.right, Math.max(bars.bottom, keyboard.bottom));
            } else {
                view.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                        insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            }
            return insets;
        });
        page = new FrameLayout(activity);
        page.addView(scroll, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        root.addView(page, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        tabs = new LinearLayout(activity);
        tabs.setOrientation(LinearLayout.HORIZONTAL);
        tabs.setVisibility(View.GONE);
        tabs.setMinimumHeight(dp(64));
        root.addView(tabs, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        activity.setContentView(root);
        root.requestApplyInsets();
        if (activity instanceof StationActivity) { ((StationActivity) activity).chrome(this); }
    }

    void restoreDisplayState(android.os.Bundle state) {
        displayState = state;
        if (state != null) { scroll.post(() -> scroll.scrollTo(0, state.getInt("station_scroll"))); }
    }

    void saveDisplayState(android.os.Bundle state) {
        state.putInt("station_scroll", scroll.getScrollY());
        for (Disclosure item : disclosures) { state.putBoolean("disclosure_" + item.title, item.expanded); }
    }

    LinearLayout card() {
        LinearLayout card = new LinearLayout(activity);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundResource(R.drawable.bg_card);
        card.setOutlineProvider(ViewOutlineProvider.BACKGROUND);
        card.setClipToOutline(true);
        if (!night) {
            card.setElevation(dp(1) + activity.getResources().getDisplayMetrics().density * 0.5f);
        }
        card.setPadding(dp(Metrics.cardPad), dp(Metrics.cardPad), dp(Metrics.cardPad), dp(Metrics.cardPad));
        LinearLayout.LayoutParams params = matchWrap();
        if (column.getChildCount() > 0) {
            params.topMargin = dp(Metrics.cardGap);
        }
        column.addView(card, params);
        return card;
    }

    void groupTitle(LinearLayout card, String label) {
        TextView title = text(Metrics.titleSp);
        title.setText(StationText.translate(label));
        title.setTypeface(medium);
        title.setIncludeFontPadding(false);
        heading(title);
        title.setPadding(0, dp(4), 0, dp(6));
        card.addView(title, matchWrap());
    }

    boolean stackedRows() {
        Configuration config = activity.getResources().getConfiguration();
        return config.fontScale > 1.3f || config.screenWidthDp < 340;
    }

    /** Infrequent help stays available without filling the settings page. */
    Disclosure disclosure(String title, boolean expanded) {
        LinearLayout card = card();
        Disclosure item = new Disclosure(card, title, displayState != null
                ? displayState.getBoolean("disclosure_" + title, expanded) : expanded);
        disclosures.add(item);
        return item;
    }

    final class Disclosure {
        final LinearLayout body;
        final Link link;
        final String title;
        boolean expanded;

        Disclosure(LinearLayout card, String title, boolean expanded) {
            this.title = title;
            this.expanded = expanded;
            link = statusLinkRow(card, R.drawable.ic_status_about, title, view -> {
                this.expanded = !this.expanded;
                paint();
            });
            body = new LinearLayout(activity);
            body.setOrientation(LinearLayout.VERTICAL);
            card.addView(body, matchWrap());
            hairline(body, 16);
            paint();
        }

        private void paint() {
            body.setVisibility(expanded ? View.VISIBLE : View.GONE);
            link.chevron.setRotation(expanded ? 270 : 90);
            link.row.setContentDescription(StationText.translate(title + (expanded ? "，收起" : "，展开")));
            link.row.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
            if (Build.VERSION.SDK_INT >= 30) {
                link.row.setStateDescription(StationText.translate(expanded ? "已展开" : "已折叠"));
            }
        }
    }

    /** 分组标题右侧的总开关；标题可换行，开关始终保留独立点击空间。 */
    Switch groupSwitch(LinearLayout card, String label, String controlLabel) {
        LinearLayout line = row();
        line.setMinimumHeight(dp(Metrics.rowMin));
        line.setPadding(dp(Metrics.cardPad), dp(4), dp(8), 0);
        TextView title = text(Metrics.titleSp);
        title.setText(StationText.translate(label));
        title.setTypeface(medium);
        title.setIncludeFontPadding(false);
        heading(title);
        LinearLayout.LayoutParams titleParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        titleParams.setMarginEnd(dp(12));
        line.addView(title, titleParams);
        Switch toggle = new Switch(activity);
        toggle.setId(View.generateViewId());
        toggle.setContentDescription(StationText.translate(controlLabel));
        toggle.setMinimumWidth(dp(54));
        toggle.setMinimumHeight(dp(Metrics.touch));
        toggle.setSplitTrack(false);
        tintSwitch(toggle);
        title.setLabelFor(toggle.getId());
        line.addView(toggle, wrap());
        line.setClickable(true);
        line.setOnClickListener(view -> { if (toggle.isEnabled()) { toggle.toggle(); } });
        line.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        ripple(line);
        card.addView(line, matchWrap());
        return toggle;
    }

    void back(String label) {
        LinearLayout bar = row();
        bar.setMinimumHeight(dp(Metrics.touch));
        bar.setPadding(0, dp(2), 0, dp(2));
        FrameLayout hit = new FrameLayout(activity);
        hit.setMinimumWidth(dp(Metrics.touch));
        hit.setMinimumHeight(dp(Metrics.touch));
        ImageView mark = glyph(R.drawable.ic_back, 22, ink());
        hit.addView(mark, new FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER));
        hit.setContentDescription(StationText.translate("返回"));
        hit.setClickable(true);
        hit.setOnClickListener(view -> activity.finish());
        ripple(hit);
        bar.addView(hit, new LinearLayout.LayoutParams(dp(Metrics.touch), dp(Metrics.touch)));
        TextView title = text(Metrics.pageTitleSp);
        title.setText(StationText.translate(label));
        title.setTypeface(medium);
        title.setIncludeFontPadding(false);
        heading(title);
        LinearLayout.LayoutParams titleParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        titleParams.setMarginStart(dp(4));
        bar.addView(title, titleParams);
        column.addView(bar, matchWrap());
    }

    void homeHeader(String label, View.OnClickListener settings) {
        LinearLayout bar = row();
        TextView title = text(Metrics.pageTitleSp);
        title.setText(StationText.translate(label));
        title.setTypeface(medium);
        heading(title);
        bar.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));
        ImageButton settingsButton = new ImageButton(activity);
        settingsButton.setImageResource(R.drawable.ic_settings);
        settingsButton.setImageTintList(ColorStateList.valueOf(ink()));
        settingsButton.setScaleType(ImageView.ScaleType.CENTER);
        settingsButton.setPadding(0, 0, 0, 0);
        settingsButton.setBackground(null);
        settingsButton.setMinimumWidth(dp(Metrics.touch));
        settingsButton.setMinimumHeight(dp(Metrics.touch));
        settingsButton.setContentDescription(StationText.translate("设置"));
        settingsButton.setTooltipText(StationText.translate("设置"));
        settingsButton.setOnClickListener(settings);
        ripple(settingsButton);
        bar.addView(settingsButton, new LinearLayout.LayoutParams(dp(Metrics.touch), dp(Metrics.touch)));
        column.addView(bar, matchWrap());
    }

    Button homeAction(String label, int iconRes, View.OnClickListener click) {
        Button button = textAction(label, click);
        button.setPadding(dp(12), dp(6), dp(12), dp(6));
        button.setGravity(Gravity.CENTER);
        button.setBackgroundResource(R.drawable.bg_home_action);
        button.setBackgroundTintList(null);
        button.setStateListAnimator(null);
        button.setTextColor(new ColorStateList(new int[][] {
                new int[] {-android.R.attr.state_enabled}, new int[] {}},
                new int[] {muted(), ink()}));
        setActionIcon(button, iconRes);
        return button;
    }

    void setActionIcon(Button button, int iconRes) {
        Drawable icon = activity.getDrawable(iconRes).mutate();
        icon.setBounds(0, 0, dp(20), dp(20));
        icon.setTintList(button.getTextColors());
        button.setCompoundDrawablePadding(dp(8));
        button.setCompoundDrawablesRelative(icon, null, null, null);
    }

    Button textAction(String label, View.OnClickListener click) {
        Button button = new Button(activity, null, android.R.attr.borderlessButtonStyle);
        button.setText(StationText.translate(label));
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, Metrics.captionSp);
        button.setTextColor(ink());
        button.setAllCaps(false);
        button.setMinHeight(dp(Metrics.touch));
        button.setMinimumHeight(dp(Metrics.touch));
        button.setOnClickListener(click);
        return button;
    }

    Badge disc(int iconRes) {
        return badge(48, -1, iconRes, 24);
    }

    Mark mark(int iconRes) {
        Badge badge = badge(36, Metrics.chipRadius, iconRes, 20);
        return new Mark(badge.plate, badge.icon, badge.fill);
    }

    /** 只读的左右两列，没有图标。 */
    TextView valueRow(LinearLayout card, String label) {
        LinearLayout line = row();
        boolean stacked = stackedRows();
        if (stacked) { line.setOrientation(LinearLayout.VERTICAL); line.setGravity(Gravity.START); }
        line.setMinimumHeight(dp(Metrics.factMin));
        line.setPadding(dp(Metrics.cardPad), dp(8), dp(Metrics.cardPad), dp(8));
        TextView name = text(Metrics.bodySp);
        name.setText(StationText.translate(label));
        name.setIncludeFontPadding(false);
        LinearLayout.LayoutParams nameParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        line.addView(name, stacked ? matchWrap() : nameParams);
        TextView value = text(Metrics.captionSp);
        value.setIncludeFontPadding(false);
        value.setGravity(stacked ? Gravity.START : Gravity.END);
        if (stacked) { value.setPadding(0, dp(4), 0, 0); }
        value.setTextIsSelectable(true);
        line.addView(value, stacked ? matchWrap() : wrap());
        card.addView(line, matchWrap());
        return value;
    }

    /** 只读状态。没有底托，避免看起来能点。 */
    Fact fact(LinearLayout card, int iconRes, String label) {
        LinearLayout line = row();
        line.setMinimumHeight(dp(Metrics.factMin));
        line.setPadding(dp(Metrics.cardPad), 0, dp(Metrics.cardPad), 0);
        ImageView icon = glyph(iconRes, 22, muted());
        line.addView(icon, new LinearLayout.LayoutParams(dp(22), dp(22)));
        TextView name = text(Metrics.bodySp);
        name.setText(StationText.translate(label));
        name.setIncludeFontPadding(false);
        LinearLayout.LayoutParams nameParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        nameParams.setMarginStart(dp(12));
        line.addView(name, nameParams);
        TextView value = text(Metrics.captionSp);
        value.setIncludeFontPadding(false);
        value.setGravity(Gravity.END);
        line.addView(value, wrap());
        card.addView(line, matchWrap());
        return new Fact(icon, value);
    }

    Control switchRow(LinearLayout card, int iconRes, String label) {
        return switchRow(card, iconRes, label, true);
    }

    Control switchRow(LinearLayout card, int iconRes, String label, boolean localize) {
        Mark mark = mark(iconRes);
        LinearLayout line = row();
        line.setMinimumHeight(dp(Metrics.rowMin));
        line.setPadding(dp(14), 0, dp(8), 0);
        line.addView(mark.plate, new LinearLayout.LayoutParams(dp(36), dp(36)));
        TextView name = text(Metrics.bodySp);
        name.setText(localize ? StationText.translate(label) : label);
        name.setIncludeFontPadding(false);
        // Let long names grow with the user's font size.
        LinearLayout.LayoutParams nameParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        nameParams.setMarginStart(dp(12));
        line.addView(name, nameParams);
        Switch toggle = new Switch(activity);
        toggle.setId(View.generateViewId());
        toggle.setContentDescription(localize ? StationText.translate(label) : label);
        toggle.setMinimumWidth(dp(54));
        toggle.setMinimumHeight(dp(Metrics.touch));
        toggle.setSplitTrack(false);
        tintSwitch(toggle);
        name.setLabelFor(toggle.getId());
        name.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        line.addView(toggle, wrap());
        line.setClickable(true);
        line.setOnClickListener(view -> { if (toggle.isEnabled()) { toggle.toggle(); } });
        line.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        ripple(line);
        card.addView(line, matchWrap());
        paintOff(mark);
        return new Control(toggle, mark, line, name);
    }

    /** 上一页和下一页。文字按钮保持 48dp 触控高度，页码不靠颜色区分。 */
    PageNav pageNav(LinearLayout parent) {
        LinearLayout line = row();
        line.setMinimumHeight(dp(Metrics.touch));
        line.setPadding(dp(8), 0, dp(8), dp(8));
        TextView previous = pageAction("上一页");
        TextView label = text(Metrics.captionSp);
        label.setGravity(Gravity.CENTER);
        label.setTextColor(muted());
        TextView next = pageAction("下一页");
        line.addView(previous, new LinearLayout.LayoutParams(0, dp(Metrics.touch), 1f));
        LinearLayout.LayoutParams labelParams = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        labelParams.gravity = Gravity.CENTER_VERTICAL;
        line.addView(label, labelParams);
        line.addView(next, new LinearLayout.LayoutParams(0, dp(Metrics.touch), 1f));
        parent.addView(line, matchWrap());
        return new PageNav(previous, next, label);
    }

    private TextView pageAction(String label) {
        TextView view = text(Metrics.bodySp);
        view.setMinHeight(dp(Metrics.touch));
        view.setGravity(Gravity.CENTER);
        view.setText(StationText.translate(label));
        view.setContentDescription(StationText.translate(label));
        view.setClickable(true);
        view.setFocusable(true);
        ripple(view);
        return view;
    }

    void showAppRow(Control row, String title, boolean checked) {
        row.label.setText(title);
        row.toggle.setOnCheckedChangeListener(null);
        row.toggle.setChecked(checked);
        row.toggle.setContentDescription(StationText.translate("同步 " + title + " 的通知"));
    }

    void placeholder(Control row) {
        row.mark.icon.setImageResource(R.drawable.ic_status_notify);
        paintOff(row.mark);
    }

    void showIcon(Control row, android.graphics.drawable.Drawable icon) {
        row.mark.icon.setImageDrawable(icon);
        row.mark.icon.clearColorFilter();
    }

    TextView linkRow(LinearLayout card, int iconRes, String label, View.OnClickListener click) {
        return statusLinkRow(card, iconRes, label, click).value;
    }

    void issueRow(LinearLayout parent, String title, String detail, View.OnClickListener click) {
        LinearLayout line = row();
        line.setMinimumHeight(dp(Metrics.rowMin));
        line.setPadding(dp(Metrics.cardPad), dp(10), dp(14), dp(10));
        LinearLayout words = new LinearLayout(activity);
        words.setOrientation(LinearLayout.VERTICAL);
        TextView name = text(Metrics.bodySp);
        name.setText(StationText.translate(title));
        name.setTypeface(medium);
        name.setTextColor(waiting());
        words.addView(name, matchWrap());
        TextView explanation = text(Metrics.captionSp);
        explanation.setText(StationText.translate(detail));
        explanation.setTextColor(muted());
        explanation.setLineSpacing(0, 1.2f);
        LinearLayout.LayoutParams gap = matchWrap();
        gap.topMargin = dp(4);
        words.addView(explanation, gap);
        line.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        ImageView arrow = glyph(R.drawable.ic_chevron, 18, muted());
        LinearLayout.LayoutParams arrowParams = new LinearLayout.LayoutParams(dp(18), dp(18));
        arrowParams.setMarginStart(dp(8));
        line.addView(arrow, arrowParams);
        line.setContentDescription(StationText.translate(title + "。" + detail + "。查看处理方法"));
        line.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        words.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        arrow.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        line.setClickable(true);
        line.setOnClickListener(click);
        ripple(line);
        parent.addView(line, matchWrap());
    }

    Link statusLinkRow(LinearLayout card, int iconRes, String label, View.OnClickListener click) {
        return statusLinkRow(card, iconRes, label, null, click);
    }

    Link statusLinkRow(LinearLayout card, int iconRes, String label, String subtitle, View.OnClickListener click) {
        boolean stacked = stackedRows();
        Mark mark = mark(iconRes);
        mark.fill.setColor(color(R.color.well));
        mark.icon.setColorFilter(ink(), PorterDuff.Mode.SRC_IN);
        LinearLayout line = row();
        line.setMinimumHeight(dp(Metrics.rowMin));
        line.setPadding(dp(14), 0, dp(10), 0);
        line.addView(mark.plate, new LinearLayout.LayoutParams(dp(36), dp(36)));
        TextView name = text(Metrics.bodySp);
        name.setText(StationText.translate(label));
        name.setIncludeFontPadding(false);
        LinearLayout.LayoutParams nameParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        nameParams.setMarginStart(dp(12));
        LinearLayout words = new LinearLayout(activity);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(0, dp(10), 0, dp(10));
        words.addView(name, matchWrap());
        if (subtitle != null) {
            TextView detail = text(Metrics.captionSp);
            detail.setText(StationText.translate(subtitle));
            detail.setTextColor(muted());
            detail.setPadding(0, dp(4), 0, 0);
            words.addView(detail, matchWrap());
        }
        line.addView(words, nameParams);
        TextView value = text(Metrics.captionSp);
        value.setIncludeFontPadding(false);
        value.setGravity(stacked ? Gravity.START : Gravity.END);
        if (!stacked) {
            value.setMaxLines(2);
            value.setMaxWidth(dp(112));
            value.setEllipsize(android.text.TextUtils.TruncateAt.END);
        }
        LinearLayout.LayoutParams valueParams = wrap();
        valueParams.setMarginStart(dp(8));
        if (stacked) { words.addView(value, matchWrap()); }
        else { line.addView(value, valueParams); }
        value.setVisibility(View.GONE);
        value.addTextChangedListener(new android.text.TextWatcher() {
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            public void onTextChanged(CharSequence s, int start, int before, int count) {
                value.setVisibility(s.length() == 0 ? View.GONE : View.VISIBLE);
            }
            public void afterTextChanged(android.text.Editable editable) {}
        });
        ImageView chevron = glyph(R.drawable.ic_chevron, 18, muted());
        LinearLayout.LayoutParams chevronParams = new LinearLayout.LayoutParams(dp(18), dp(18));
        chevronParams.setMarginStart(dp(2));
        line.addView(chevron, chevronParams);
        line.setClickable(true);
        line.setOnClickListener(click);
        ripple(line);
        card.addView(line, matchWrap());
        return new Link(mark, value, line, chevron);
    }

    TextView address(LinearLayout card) {
        TextView view = text(Metrics.codeSp);
        view.setTypeface(Typeface.MONOSPACE);
        view.setTextColor(muted());
        view.setIncludeFontPadding(false);
        view.setTextIsSelectable(true);
        view.setPadding(dp(12), dp(8), dp(12), dp(8));
        GradientDrawable chip = new GradientDrawable();
        chip.setCornerRadius(dp(Metrics.chipRadius));
        chip.setColor(color(R.color.page));
        view.setBackground(chip);
        LinearLayout.LayoutParams params = matchWrap();
        params.setMarginStart(dp(62));
        params.setMarginEnd(dp(14));
        params.bottomMargin = dp(8);
        card.addView(view, params);
        return view;
    }

    TextView paragraph(LinearLayout parent, String value) {
        TextView view = text(Metrics.captionSp);
        view.setText(StationText.translate(value));
        view.setTextColor(muted());
        view.setLineSpacing(0, 1.2f);
        view.setPadding(dp(Metrics.cardPad), dp(8), dp(Metrics.cardPad), dp(12));
        parent.addView(view, matchWrap());
        return view;
    }

    EditText field(LinearLayout parent, String label, String hint, boolean secret) {
        LinearLayout group = new LinearLayout(activity);
        group.setOrientation(LinearLayout.VERTICAL);
        group.setPadding(dp(Metrics.cardPad), dp(10), dp(Metrics.cardPad), dp(8));
        TextView title = text(Metrics.captionSp);
        title.setText(StationText.translate(label));
        title.setTypeface(medium);
        group.addView(title, matchWrap());
        EditText input = new EditText(activity);
        input.setId(View.generateViewId());
        input.setTextSize(TypedValue.COMPLEX_UNIT_SP, Metrics.bodySp);
        input.setTextColor(ink());
        input.setHintTextColor(muted());
        input.setHint(StationText.translate(hint));
        input.setSingleLine(true);
        input.setMinimumHeight(dp(Metrics.touch));
        input.setInputType(secret ? InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD
                : InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        input.setImeOptions(EditorInfo.IME_ACTION_NEXT | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        input.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        input.setSaveEnabled(!secret);
        title.setLabelFor(input.getId());
        group.addView(input, matchWrap());
        parent.addView(group, matchWrap());
        return input;
    }

    Button action(LinearLayout parent, String label, boolean primary, View.OnClickListener listener) {
        Button button = new Button(activity);
        button.setText(StationText.translate(label));
        button.setAllCaps(false);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, Metrics.bodySp);
        int height = primary ? Metrics.primaryButton : Metrics.touch;
        button.setMinHeight(dp(height));
        button.setMinimumHeight(dp(height));
        if (primary) {
            button.setBackgroundTintList(new ColorStateList(new int[][] {
                    new int[] {-android.R.attr.state_enabled}, new int[] {}},
                    new int[] {color(R.color.well), held()}));
            button.setTextColor(new ColorStateList(new int[][] {
                    new int[] {-android.R.attr.state_enabled}, new int[] {}},
                    new int[] {muted(), color(R.color.on_held)}));
        }
        button.setOnClickListener(listener);
        LinearLayout.LayoutParams params = matchWrap();
        params.setMarginStart(dp(Metrics.cardPad));
        params.setMarginEnd(dp(Metrics.cardPad));
        params.topMargin = dp(8);
        params.bottomMargin = dp(8);
        parent.addView(button, params);
        return button;
    }

    Notice notice(LinearLayout card) {
        TextView view = text(Metrics.captionSp);
        view.setIncludeFontPadding(false);
        view.setLineSpacing(0f, 1.25f);
        view.setPadding(dp(12), dp(10), dp(12), dp(10));
        GradientDrawable fill = new GradientDrawable();
        fill.setCornerRadius(dp(Metrics.controlRadius));
        view.setBackground(fill);
        view.setVisibility(View.GONE);
        LinearLayout.LayoutParams params = matchWrap();
        params.setMarginStart(dp(12));
        params.setMarginEnd(dp(12));
        params.topMargin = dp(4);
        params.bottomMargin = dp(8);
        card.addView(view, params);
        return new Notice(view, fill);
    }

    View hairline(LinearLayout parent, int startDp) {
        View line = new View(activity);
        line.setBackgroundColor(color(R.color.hairline));
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Math.max(1, dp(0.5f)));
        params.setMarginStart(dp(startDp));
        params.setMarginEnd(dp(16));
        parent.addView(line, params);
        return line;
    }

    void paintOn(Mark mark, boolean on) {
        if (on) {
            mark.fill.setColor((held() & 0x00FFFFFF) | 0x1A000000);
            mark.icon.setColorFilter(held(), PorterDuff.Mode.SRC_IN);
            return;
        }
        paintOff(mark);
    }

    TextView text(float sp) {
        TextView view = new TextView(activity);
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        view.setTextColor(ink());
        return view;
    }

    int held() {
        return color(R.color.held);
    }

    int emphasis() {
        return color(R.color.emphasis);
    }

    int waiting() {
        return color(R.color.waiting);
    }

    int ink() {
        return resolve(android.R.attr.textColorPrimary);
    }

    int muted() {
        return color(R.color.muted);
    }

    int dp(float value) {
        return Math.round(value * activity.getResources().getDisplayMetrics().density);
    }

    private void paintOff(Mark mark) {
        mark.fill.setColor(color(R.color.well));
        mark.icon.setColorFilter(muted(), PorterDuff.Mode.SRC_IN);
    }

    private Badge badge(int sizeDp, int radiusDp, int iconRes, int iconDp) {
        FrameLayout plate = new FrameLayout(activity);
        GradientDrawable fill = new GradientDrawable();
        if (radiusDp < 0) {
            fill.setShape(GradientDrawable.OVAL);
        } else {
            fill.setCornerRadius(dp(radiusDp));
        }
        fill.setColor(color(R.color.well));
        plate.setBackground(fill);
        plate.setOutlineProvider(ViewOutlineProvider.BACKGROUND);
        plate.setClipToOutline(true);
        ImageView icon = glyph(iconRes, iconDp, ink());
        plate.addView(icon, new FrameLayout.LayoutParams(dp(iconDp), dp(iconDp), Gravity.CENTER));
        return new Badge(plate, icon, fill);
    }

    private ImageView glyph(int res, int sizeDp, int tint) {
        ImageView view = new ImageView(activity);
        view.setImageResource(res);
        view.setColorFilter(tint, PorterDuff.Mode.SRC_IN);
        view.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        view.setMinimumWidth(dp(sizeDp));
        view.setMinimumHeight(dp(sizeDp));
        return view;
    }

    private LinearLayout row() {
        LinearLayout line = new LinearLayout(activity);
        line.setOrientation(LinearLayout.HORIZONTAL);
        line.setGravity(Gravity.CENTER_VERTICAL);
        return line;
    }

    void ripple(View view) {
        TypedValue selectable = new TypedValue();
        activity.getTheme().resolveAttribute(android.R.attr.selectableItemBackground, selectable, true);
        if (selectable.resourceId == 0) {
            return;
        }
        Drawable ripple = activity.getDrawable(selectable.resourceId);
        if (ripple != null) {
            view.setForeground(ripple);
        }
    }

    private void tintSwitch(Switch toggle) {
        int[][] states = new int[][] {
                new int[] {android.R.attr.state_checked},
                new int[] {}
        };
        toggle.setThumbTintList(new ColorStateList(states, new int[] {color(R.color.on_held), color(R.color.page)}));
        toggle.setTrackTintList(new ColorStateList(states, new int[] {color(R.color.held), color(R.color.track)}));
    }

    private void heading(TextView view) {
        if (Build.VERSION.SDK_INT >= 28) {
            view.setAccessibilityHeading(true);
        }
    }

    private int color(int res) {
        return activity.getColor(res);
    }

    private int resolve(int attribute) {
        TypedValue typed = new TypedValue();
        activity.getTheme().resolveAttribute(attribute, typed, true);
        if (typed.resourceId != 0) {
            return activity.getColor(typed.resourceId);
        }
        return typed.data;
    }

    private void applySystemBars() {
        if (Build.VERSION.SDK_INT >= 29) {
            activity.getWindow().setStatusBarContrastEnforced(false);
            activity.getWindow().setNavigationBarContrastEnforced(false);
        }
        View decor = activity.getWindow().getDecorView();
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController controller = decor.getWindowInsetsController();
            if (controller != null) {
                int mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                        | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                controller.setSystemBarsAppearance(night ? 0 : mask, mask);
            }
            return;
        }
        int flags = decor.getSystemUiVisibility();
        if (night) {
            flags &= ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            flags &= ~View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        } else {
            flags |= View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            flags |= View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        }
        decor.setSystemUiVisibility(flags);
    }

    /** 横向一行里的右侧控件。用 match_parent 会占满整行，左侧标签宽度变成 0。 */
    private static LinearLayout.LayoutParams wrap() {
        return new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    private static LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    static final class Badge {
        final FrameLayout plate;
        final ImageView icon;
        final GradientDrawable fill;

        Badge(FrameLayout plate, ImageView icon, GradientDrawable fill) {
            this.plate = plate;
            this.icon = icon;
            this.fill = fill;
        }
    }

    static final class Mark {
        final FrameLayout plate;
        final ImageView icon;
        final GradientDrawable fill;

        Mark(FrameLayout plate, ImageView icon, GradientDrawable fill) {
            this.plate = plate;
            this.icon = icon;
            this.fill = fill;
        }
    }

    static final class Fact {
        final ImageView icon;
        final TextView value;

        Fact(ImageView icon, TextView value) {
            this.icon = icon;
            this.value = value;
        }
    }

    static final class Link {
        final Mark mark;
        final TextView value;
        final View row;
        final ImageView chevron;

        Link(Mark mark, TextView value, View row, ImageView chevron) {
            this.mark = mark;
            this.value = value;
            this.row = row;
            this.chevron = chevron;
        }
    }

    static final class PageNav {
        final TextView previous;
        final TextView next;
        final TextView label;

        PageNav(TextView previous, TextView next, TextView label) {
            this.previous = previous;
            this.next = next;
            this.label = label;
        }
    }

    static final class Control {
        final Switch toggle;
        final Mark mark;
        final View row;
        final TextView label;

        Control(Switch toggle, Mark mark, View row, TextView label) {
            this.toggle = toggle;
            this.mark = mark;
            this.row = row;
            this.label = label;
        }

        void setEnabled(boolean enabled) {
            toggle.setEnabled(enabled);
            row.setEnabled(enabled);
            row.setAlpha(enabled ? 1f : 0.5f);
        }
    }

    int iconRes(RedesignContract.IconKey key) {
        switch (key) {
            case HOME: return R.drawable.ic_tab_home;
            case CAPABILITY: return R.drawable.ic_tab_capability;
            case ACTIVITY: return R.drawable.ic_tab_activity;
            case SETTINGS: return R.drawable.ic_settings;
            case SEND: return R.drawable.ic_action_send;
            case PAUSE: return R.drawable.ic_pause;
            case PLAY: return R.drawable.ic_play;
            case RETRY: return R.drawable.ic_action_retry;
            case PAIR: return R.drawable.ic_action_pair;
            case LOCAL: return R.drawable.ic_status_computer;
            case USB: return R.drawable.ic_status_usb;
            case WIFI: return R.drawable.ic_status_wifi;
            case REMOTE: return R.drawable.ic_status_cloud;
            case MIC: return R.drawable.ic_status_mic;
            case SCREEN: return R.drawable.ic_status_screen_cast;
            case CLIPBOARD: return R.drawable.ic_status_clipboard;
            case NOTIFY: return R.drawable.ic_status_notify;
            case PROMPT: return R.drawable.ic_status_prompt;
            case FOLDER: return R.drawable.ic_status_files;
            case EDIT: return R.drawable.ic_status_file_edit;
            case OPEN: return R.drawable.ic_status_file_open;
            case CAPTURE: return R.drawable.ic_status_capture;
            case AWAKE: return R.drawable.ic_status_awake;
            case TORCH: return R.drawable.ic_status_torch;
            case SHELL: return R.drawable.ic_status_terminal;
            case MCP: return R.drawable.ic_status_mcp;
            case CLOCK: return R.drawable.ic_status_clock;
            case ALERT: return R.drawable.ic_status_alert;
            case CHECK: return R.drawable.ic_check;
            case SHIELD: return R.drawable.ic_status_permission;
            default: return R.drawable.ic_status_about;
        }
    }

    int routeIcon(RedesignContract.RouteIcon icon) {
        switch (icon) {
            case LOCAL_USB: return R.drawable.ic_status_usb;
            case LOCAL_WIFI: return R.drawable.ic_status_wifi;
            case LOCAL_GENERIC: return R.drawable.ic_status_computer;
            case REMOTE_ONLINE: return R.drawable.ic_status_cloud;
            case CHECKING: return R.drawable.ic_status_clock;
            case UNCONFIGURED: return R.drawable.ic_status_cloud_off;
            case OFFLINE:
            default: return R.drawable.ic_status_cloud_off;
        }
    }

    int toneColor(RedesignContract.Tone tone) {
        switch (tone) {
            case POSITIVE: return held();
            case ATTENTION: return waiting();
            case DANGER: return color(R.color.error);
            case NEUTRAL:
            default: return muted();
        }
    }

    LinearLayout framelessContainer() {
        LinearLayout box = new LinearLayout(activity);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setBackgroundColor(color(R.color.page));
        box.setElevation(0f);
        int widthDp = Math.max(1, activity.getResources().getConfiguration().screenWidthDp);
        float font = activity.getResources().getConfiguration().fontScale;
        if (!Float.isFinite(font) || font <= 0f) {
            font = 1f;
        }
        int margin = dp(new RedesignContract.Viewport(widthDp, font).horizontalMarginDp()) - column.getPaddingLeft();
        LinearLayout.LayoutParams params = matchWrap();
        params.setMarginStart(margin);
        params.setMarginEnd(margin);
        column.addView(box, params);
        return box;
    }

    TextView sectionLabel(LinearLayout parent, String title) {
        TextView view = text(Metrics.captionSp);
        view.setText(StationText.translate(title));
        view.setTypeface(medium);
        view.setTextColor(muted());
        heading(view);
        LinearLayout.LayoutParams params = matchWrap();
        params.topMargin = dp(16);
        params.bottomMargin = dp(4);
        parent.addView(view, params);
        return view;
    }

    LinearLayout actionPairBar(LinearLayout parent) {
        return actionPairBar(parent, true);
    }

    LinearLayout actionPairBar(LinearLayout parent, boolean stackWhenTight) {
        float font = activity.getResources().getConfiguration().fontScale;
        int widthDp = Math.max(1, activity.getResources().getConfiguration().screenWidthDp);
        return actionPairBarStacked(parent, stackWhenTight && (font > 1.3f || widthDp <= 274));
    }

    LinearLayout actionPairBarStacked(LinearLayout parent, boolean stack) {
        LinearLayout bar = new LinearLayout(activity);
        bar.setOrientation(stack ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams params = matchWrap();
        params.topMargin = dp(8);
        params.bottomMargin = dp(8);
        parent.addView(bar, params);
        actionBar = bar;
        return bar;
    }

    Button pillButton(String label, int icon, boolean primary, View.OnClickListener listener) {
        Button button = new Button(activity);
        button.setText(StationText.translate(label));
        button.setAllCaps(false);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, Metrics.bodySp);
        button.setMinHeight(dp(Metrics.primaryButton));
        button.setMinimumHeight(dp(Metrics.primaryButton));
        button.setPadding(dp(16), 0, dp(16), 0);
        int foreground = primary ? color(R.color.on_held) : color(R.color.note_text);
        Drawable mark = activity.getDrawable(icon);
        if (mark != null) {
            mark = mark.mutate();
            mark.setTint(foreground);
            mark.setBounds(0, 0, dp(18), dp(18));
            button.setCompoundDrawablesRelative(mark, null, null, null);
            button.setCompoundDrawablePadding(dp(8));
        }
        GradientDrawable fill = new GradientDrawable();
        fill.setCornerRadius(dp(Metrics.cardRadius));
        fill.setColor(primary ? color(R.color.held) : color(R.color.well));
        button.setBackground(fill);
        button.setTextColor(foreground);
        button.setOnClickListener(listener);
        boolean stack = actionBar.getOrientation() == LinearLayout.VERTICAL;
        LinearLayout.LayoutParams params;
        if (stack) {
            params = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            if (actionBar.getChildCount() > 0) {
                params.topMargin = dp(Metrics.cardGap);
            }
        } else if (actionBar.getChildCount() == 0) {
            params = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        } else {
            View first = actionBar.getChildAt(0);
            LinearLayout.LayoutParams firstParams = (LinearLayout.LayoutParams) first.getLayoutParams();
            firstParams.weight = 1.75f;
            first.setLayoutParams(firstParams);
            params = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
            params.setMarginStart(dp(Metrics.cardGap));
        }
        actionBar.addView(button, params);
        return button;
    }

    LinearLayout sharingContainer(LinearLayout parent) {
        LinearLayout box = new LinearLayout(activity);
        box.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable fill = new GradientDrawable();
        fill.setCornerRadius(dp(Metrics.cardRadius));
        fill.setColor(color(R.color.rose));
        box.setBackground(fill);
        box.setOutlineProvider(ViewOutlineProvider.BACKGROUND);
        box.setClipToOutline(true);
        box.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        LinearLayout.LayoutParams params = matchWrap();
        params.topMargin = dp(8);
        params.bottomMargin = dp(4);
        parent.addView(box, params);
        return box;
    }

    void addSharingRow(LinearLayout container, int icon, String title, String subtitle,
                       String actionLabel, String actionDescription, boolean enabled,
                       View.OnClickListener stop) {
        if (container.getChildCount() > 0) {
            View line = new View(activity);
            line.setBackgroundColor((color(R.color.error) & 0x00FFFFFF) | 0x33000000);
            container.addView(line, new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, Math.max(1, dp(1))));
        }
        LinearLayout row = row();
        row.setMinimumHeight(dp(Metrics.tallRowMin));
        row.setPadding(dp(12), dp(8), dp(8), dp(8));
        row.addView(glyph(icon, 22, color(R.color.error)), new LinearLayout.LayoutParams(dp(22), dp(22)));
        LinearLayout words = new LinearLayout(activity);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(dp(12), 0, dp(8), 0);
        TextView name = text(Metrics.captionSp);
        name.setText(StationText.translate(title));
        name.setTypeface(medium);
        name.setTextColor(color(R.color.note_text));
        words.addView(name, matchWrap());
        if (subtitle != null && !subtitle.isEmpty()) {
            TextView detail = text(Metrics.microSp);
            detail.setText(StationText.translate(subtitle));
            detail.setTextColor(muted());
            detail.setPadding(0, dp(2), 0, 0);
            words.addView(detail, matchWrap());
        }
        row.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button button = new Button(activity);
        button.setText(StationText.translate(actionLabel));
        button.setAllCaps(false);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, Metrics.captionSp);
        button.setMinWidth(dp(64));
        button.setMinimumWidth(dp(64));
        button.setMinHeight(dp(Metrics.touch));
        button.setMinimumHeight(dp(Metrics.touch));
        button.setPadding(dp(8), 0, dp(8), 0);
        GradientDrawable chip = new GradientDrawable();
        chip.setCornerRadius(dp(Metrics.chipRadius));
        chip.setColor(color(R.color.error));
        button.setBackground(chip);
        button.setTextColor(color(R.color.on_held));
        button.setContentDescription(StationText.translate(actionDescription));
        button.setEnabled(enabled);
        button.setClickable(enabled);
        button.setAlpha(enabled ? 1f : 0.67f);
        button.setOnClickListener(stop);
        row.addView(button, wrap());
        container.addView(row, matchWrap());
    }

    Button nudgeBanner(LinearLayout parent, int icon, String label, View.OnClickListener listener) {
        Button button = new Button(activity);
        button.setText(StationText.translate(label));
        button.setAllCaps(false);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, Metrics.captionSp);
        button.setGravity(Gravity.CENTER_VERTICAL | Gravity.START);
        button.setMinHeight(dp(Metrics.rowMin));
        button.setMinimumHeight(dp(Metrics.rowMin));
        button.setPadding(dp(14), dp(8), dp(12), dp(8));
        int ink = color(R.color.waiting);
        Drawable mark = activity.getDrawable(icon);
        Drawable arrow = activity.getDrawable(R.drawable.ic_chevron);
        if (mark != null) {
            mark = mark.mutate();
            mark.setTint(ink);
            mark.setBounds(0, 0, dp(18), dp(18));
        }
        if (arrow != null) {
            arrow = arrow.mutate();
            arrow.setTint(ink);
            arrow.setBounds(0, 0, dp(16), dp(16));
        }
        button.setCompoundDrawablesRelative(mark, null, arrow, null);
        button.setCompoundDrawablePadding(dp(8));
        GradientDrawable fill = new GradientDrawable();
        fill.setCornerRadius(dp(Metrics.controlRadius));
        fill.setColor(color(R.color.soft));
        button.setBackground(fill);
        button.setTextColor(ink);
        button.setOnClickListener(listener);
        LinearLayout.LayoutParams params = matchWrap();
        params.topMargin = dp(8);
        params.bottomMargin = dp(4);
        parent.addView(button, params);
        return button;
    }

    static final class BorderlessRow {
        final View row;

        BorderlessRow(View row) {
            this.row = row;
        }
    }

    BorderlessRow borderlessRow(LinearLayout parent, int icon, String title, String sub, String tail,
                                 int tailColor, boolean showDivider, View.OnClickListener listener) {
        float font = activity.getResources().getConfiguration().fontScale;
        boolean large = font > 1.3f && tail != null && !tail.isEmpty();
        LinearLayout line = new LinearLayout(activity);
        line.setOrientation(large ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
        line.setGravity(large ? Gravity.CENTER_VERTICAL : Gravity.CENTER_VERTICAL);
        line.setMinimumHeight(dp(Metrics.listRowMin));
        line.setPadding(0, dp(8), 0, dp(8));
        LinearLayout body = row();
        body.addView(glyph(icon, 21, ink()), new LinearLayout.LayoutParams(dp(21), dp(21)));
        LinearLayout words = new LinearLayout(activity);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(dp(12), 0, dp(8), 0);
        TextView name = text(Metrics.bodySp);
        name.setText(StationText.translate(title));
        name.setTextColor(color(R.color.note_text));
        name.setTypeface(medium);
        words.addView(name, matchWrap());
        if (sub != null && !sub.isEmpty()) {
            TextView detail = text(Metrics.captionSp);
            detail.setText(StationText.translate(sub));
            detail.setTextColor(muted());
            detail.setPadding(0, dp(2), 0, 0);
            words.addView(detail, matchWrap());
        }
        body.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        TextView end = text(Metrics.captionSp);
        end.setText(tail == null ? "" : StationText.translate(tail));
        end.setTextColor(tailColor);
        end.setGravity(Gravity.END);
        if (tail == null || tail.isEmpty()) {
            end.setVisibility(View.GONE);
        }
        if (large) {
            line.addView(body, matchWrap());
            LinearLayout.LayoutParams tailParams = matchWrap();
            tailParams.setMarginStart(dp(35));
            tailParams.topMargin = dp(2);
            end.setGravity(Gravity.START);
            line.addView(end, tailParams);
        } else {
            body.addView(end, wrap());
            line.addView(body, matchWrap());
        }
        String spoken = title + (sub == null || sub.isEmpty() ? "" : "，" + sub)
                + (tail == null || tail.isEmpty() ? "" : "，" + tail);
        line.setContentDescription(StationText.translate(spoken));
        line.setClickable(listener != null);
        line.setOnClickListener(listener);
        if (listener != null) {
            ripple(line);
        }
        parent.addView(line, matchWrap());
        if (showDivider) {
            hairline(parent, 36);
        }
        return new BorderlessRow(line);
    }

    static final class OptionLine {
        final View row;
        final TextView hint;
        final Switch toggle;

        OptionLine(View row, TextView hint, Switch toggle) {
            this.row = row;
            this.hint = hint;
            this.toggle = toggle;
        }
    }

    OptionLine optionLine(LinearLayout parent, int icon, String title, String hint, int hintColor, boolean showDivider) {
        LinearLayout line = row();
        line.setMinimumHeight(dp(Metrics.listRowMin));
        line.setPadding(0, dp(8), 0, dp(8));
        line.addView(glyph(icon, 21, ink()), new LinearLayout.LayoutParams(dp(21), dp(21)));
        LinearLayout words = new LinearLayout(activity);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(dp(12), 0, dp(8), 0);
        TextView name = text(Metrics.bodySp);
        name.setText(StationText.translate(title));
        name.setTextColor(color(R.color.note_text));
        name.setTypeface(medium);
        words.addView(name, matchWrap());
        TextView detail = text(Metrics.captionSp);
        detail.setText(hint == null ? "" : StationText.translate(hint));
        detail.setTextColor(hintColor);
        detail.setPadding(0, dp(2), 0, 0);
        words.addView(detail, matchWrap());
        line.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Switch toggle = new Switch(activity);
        toggle.setMinimumWidth(dp(54));
        toggle.setMinimumHeight(dp(Metrics.touch));
        toggle.setSplitTrack(false);
        toggle.setContentDescription(StationText.translate(title));
        tintSwitch(toggle);
        line.addView(toggle, wrap());
        parent.addView(line, matchWrap());
        if (showDivider) {
            hairline(parent, 36);
        }
        return new OptionLine(words, detail, toggle);
    }

    void enableIconTabs(String[] labels, int[] icons, java.util.function.IntConsumer select) {
        iconTabs = true;
        tabs.removeAllViews();
        tabs.setBackgroundColor(color(R.color.nav));
        tabs.setMinimumHeight(dp(Metrics.rowMin));
        tabLabels = labels.clone();
        tabButtons = new Button[0];
        tabRoots = new View[labels.length];
        tabIcons = new ImageView[labels.length];
        tabCaptions = new TextView[labels.length];
        tabCapsules = new GradientDrawable[labels.length];
        for (int index = 0; index < labels.length; index++) {
            LinearLayout item = new LinearLayout(activity);
            item.setOrientation(LinearLayout.VERTICAL);
            item.setGravity(Gravity.CENTER_HORIZONTAL);
            item.setMinimumHeight(dp(Metrics.rowMin));
            item.setPadding(0, dp(4), 0, dp(4));
            FrameLayout capsule = new FrameLayout(activity);
            GradientDrawable fill = new GradientDrawable();
            fill.setCornerRadius(dp(22));
            fill.setColor(Color.TRANSPARENT);
            capsule.setBackground(fill);
            ImageView icon = glyph(index < icons.length ? icons[index] : 0, 22, muted());
            capsule.addView(icon, new FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER));
            item.addView(capsule, new LinearLayout.LayoutParams(dp(56), dp(30)));
            TextView caption = text(Metrics.microSp);
            caption.setText(StationText.translate(labels[index]));
            caption.setGravity(Gravity.CENTER);
            caption.setPadding(0, dp(2), 0, 0);
            item.addView(caption, matchWrap());
            final int chosen = index;
            item.setOnClickListener(view -> select.accept(chosen));
            item.setClickable(true);
            item.setFocusable(true);
            tabs.addView(item, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            tabRoots[index] = item;
            tabIcons[index] = icon;
            tabCaptions[index] = caption;
            tabCapsules[index] = fill;
        }
        tabs.setVisibility(View.VISIBLE);
        selectIconTab(0);
    }

    private void selectIconTab(int index) {
        boolean keepFocus = tabs.hasFocus();
        for (int i = 0; i < tabRoots.length; i++) {
            boolean chosen = i == index;
            tabCapsules[i].setColor(chosen ? color(R.color.leaf) : Color.TRANSPARENT);
            int ink = chosen ? emphasis() : muted();
            tabIcons[i].setColorFilter(ink, PorterDuff.Mode.SRC_IN);
            tabCaptions[i].setTextColor(ink);
            tabCaptions[i].setTypeface(chosen ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
            tabRoots[i].setSelected(chosen);
            String name = i < tabLabels.length ? tabLabels[i] : "";
            tabRoots[i].setContentDescription(StationText.translate(chosen ? name + "，已选中" : name));
            if (chosen && keepFocus) {
                tabRoots[i].requestFocus();
            }
        }
    }

    void enableTabs(String[] labels, java.util.function.IntConsumer select) {
        iconTabs = false;
        tabs.removeAllViews();
        tabLabels = labels.clone();
        tabButtons = new Button[labels.length];
        for (int index = 0; index < labels.length; index++) {
            Button button = new Button(activity, null, android.R.attr.borderlessButtonStyle);
            button.setText(StationText.translate(labels[index]));
            button.setAllCaps(false);
            button.setTextSize(TypedValue.COMPLEX_UNIT_SP, Metrics.bodySp);
            button.setMinHeight(dp(64));
            button.setMinimumHeight(dp(64));
            final int chosen = index;
            button.setOnClickListener(view -> select.accept(chosen));
            tabs.addView(button, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            tabButtons[index] = button;
        }
        tabs.setVisibility(View.VISIBLE);
        selectTab(0);
    }

    void selectTab(int index) {
        if (iconTabs) {
            selectIconTab(index);
            return;
        }
        boolean keepFocus = tabs.hasFocus();
        for (int i = 0; i < tabButtons.length; i++) {
            boolean chosen = i == index;
            Button button = tabButtons[i];
            button.setTextColor(chosen ? emphasis() : muted());
            button.setSelected(chosen);
            button.setTypeface(chosen ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
            String name = i < tabLabels.length ? tabLabels[i] : "";
            button.setContentDescription(StationText.translate(chosen ? name + "，已选中" : name));
            if (chosen && keepFocus) {
                button.requestFocus();
            }
        }
    }

    static final class Notice {
        final TextView view;
        final GradientDrawable fill;

        Notice(TextView view, GradientDrawable fill) {
            this.view = view;
            this.fill = fill;
        }
    }
}
