package dev.phonestation;

import android.content.Context;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.LayerDrawable;
import android.widget.FrameLayout;
import android.widget.ImageView;

/** 首页连接卡上的扁平电脑和手机。不贴状态勾，整块不单独读屏。 */
final class HomeHeroView extends FrameLayout {
    private final ImageView art;

    HomeHeroView(Context context) {
        super(context);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        art = new ImageView(context);
        art.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        art.setScaleType(ImageView.ScaleType.FIT_CENTER);
        addView(art, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
    }

    void bind(boolean online) {
        Drawable raw = getContext().getDrawable(R.drawable.bg_home_devices);
        if (raw == null) {
            return;
        }
        raw = raw.mutate();
        if (raw instanceof LayerDrawable) {
            Drawable ink = ((LayerDrawable) raw).findDrawableByLayerId(R.id.hero_device_ink);
            if (ink != null) {
                ink.mutate().setTint(getContext().getColor(online ? R.color.held : R.color.muted));
            }
        }
        art.setImageDrawable(raw);
    }
}
