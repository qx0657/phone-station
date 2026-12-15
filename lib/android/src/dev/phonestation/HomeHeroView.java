package dev.phonestation;

import android.content.Context;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.widget.FrameLayout;
import android.widget.ImageView;

/** 首页连接标题前的状态徽章。不放设备插画，整块不单独读屏。 */
final class HomeHeroView extends FrameLayout {
    private final ImageView icon;
    private final GradientDrawable fill;

    HomeHeroView(Context context) {
        super(context);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        fill = new GradientDrawable();
        fill.setShape(GradientDrawable.OVAL);
        setBackground(fill);
        icon = new ImageView(context);
        icon.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        addView(icon, new LayoutParams(dp(14), dp(14), Gravity.CENTER));
    }

    void bind(RedesignContract.HeroBadge state) {
        int ink;
        int mark;
        switch (state) {
            case CONNECTED:
                ink = 0xFF087454;
                mark = R.drawable.ic_check;
                break;
            case PAIR_UNKNOWN:
                ink = 0xFF996019;
                mark = R.drawable.ic_status_alert;
                break;
            case CHECKING:
                ink = 0xFF52655F;
                mark = R.drawable.ic_status_clock;
                break;
            case PAUSED:
                ink = 0xFF52655F;
                mark = R.drawable.ic_pause;
                break;
            case UNPAIRED:
                ink = 0xFF52655F;
                mark = R.drawable.ic_action_pair;
                break;
            case DISCONNECTED:
            default:
                ink = 0xFF52655F;
                mark = R.drawable.ic_status_cloud_off;
                break;
        }
        icon.setImageResource(mark);
        icon.setColorFilter(Color.WHITE);
        fill.setColor(ink);
        fill.setStroke(dp(2), getContext().getColor(R.color.page));
    }

    private int dp(float value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
