package dev.phonestation;

import android.content.Context;
import android.graphics.Color;
import android.graphics.ColorMatrix;
import android.graphics.ColorMatrixColorFilter;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;

/** 首页设备插画和状态徽章。整块不单独读屏，由外层中枢播报。 */
final class HomeHeroView extends FrameLayout {
    private final ImageView art;
    private final FrameLayout badge;
    private final ImageView badgeIcon;
    private final GradientDrawable badgeFill;

    HomeHeroView(Context context) {
        super(context);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        art = new ImageView(context);
        art.setImageResource(R.drawable.bg_home_hero_art);
        art.setScaleType(ImageView.ScaleType.FIT_CENTER);
        art.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        addView(art, new LayoutParams(dp(207), dp(112), Gravity.CENTER));
        badge = new FrameLayout(context);
        badgeFill = new GradientDrawable();
        badgeFill.setShape(GradientDrawable.OVAL);
        badge.setBackground(badgeFill);
        badgeIcon = new ImageView(context);
        badgeIcon.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        badge.addView(badgeIcon, new LayoutParams(dp(18), dp(18), Gravity.CENTER));
        LayoutParams badgeParams = new LayoutParams(dp(35), dp(35), Gravity.END | Gravity.BOTTOM);
        badgeParams.setMarginEnd(dp(28));
        badgeParams.bottomMargin = dp(4);
        addView(badge, badgeParams);
    }

    void bind(RedesignContract.HeroBadge state, boolean activeVisual, float fontScale) {
        boolean large = fontScale > 1.3f && fontScale < 1.95f;
        bind(state, activeVisual, fontScale, large ? 125 : 207, large ? 78 : 112);
    }

    void bind(RedesignContract.HeroBadge state, boolean activeVisual, float fontScale,
              int artWidthDp, int artHeightDp) {
        boolean urgent = fontScale >= 1.95f;
        boolean large = fontScale > 1.3f;
        art.setVisibility(urgent ? GONE : VISIBLE);
        int width = artWidthDp > 0 ? artWidthDp : (large ? 125 : 207);
        int height = artHeightDp > 0 ? artHeightDp : (large ? 78 : 112);
        LayoutParams artParams = (LayoutParams) art.getLayoutParams();
        artParams.width = dp(width);
        artParams.height = dp(height);
        art.setLayoutParams(artParams);
        if (activeVisual) {
            art.setColorFilter(null);
            art.setAlpha(1f);
        } else {
            ColorMatrix matrix = new ColorMatrix();
            matrix.setSaturation(0f);
            art.setColorFilter(new ColorMatrixColorFilter(matrix));
            art.setAlpha(0.66f);
        }
        int ink;
        int icon;
        switch (state) {
            case CONNECTED:
                ink = 0xFF087454;
                icon = R.drawable.ic_check;
                break;
            case PAIR_UNKNOWN:
                ink = 0xFF996019;
                icon = R.drawable.ic_status_alert;
                break;
            case CHECKING:
                ink = 0xFF52655F;
                icon = R.drawable.ic_status_clock;
                break;
            case PAUSED:
                ink = 0xFF52655F;
                icon = R.drawable.ic_pause;
                break;
            case UNPAIRED:
                ink = 0xFF52655F;
                icon = R.drawable.ic_action_pair;
                break;
            case DISCONNECTED:
            default:
                ink = 0xFF52655F;
                icon = R.drawable.ic_status_cloud_off;
                break;
        }
        badgeIcon.setImageResource(icon);
        badgeIcon.setColorFilter(urgent ? ink : Color.WHITE);
        LayoutParams badgeParams = (LayoutParams) badge.getLayoutParams();
        int size = dp(urgent ? 36 : 35);
        badgeParams.width = size;
        badgeParams.height = size;
        if (urgent) {
            badgeParams.gravity = Gravity.CENTER;
            badgeParams.setMarginEnd(0);
            badgeParams.bottomMargin = 0;
            badgeFill.setColor(Color.TRANSPARENT);
            badgeFill.setStroke(dp(2), ink);
        } else {
            badgeParams.gravity = Gravity.END | Gravity.BOTTOM;
            badgeParams.setMarginEnd(dp(width <= 140 || large ? 8 : 28));
            badgeParams.bottomMargin = dp(4);
            badgeFill.setColor(ink);
            int page = contextColor(R.color.page);
            badgeFill.setStroke(dp(3.5f), page);
        }
        badge.setLayoutParams(badgeParams);
    }

    private int dp(float value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private int contextColor(int res) {
        return getContext().getColor(res);
    }
}
