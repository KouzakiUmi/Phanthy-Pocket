package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.TextPaint;
import android.text.style.MetricAffectingSpan;
import android.util.TypedValue;
import android.view.View;
import android.view.Window;
import android.widget.TextView;

/** Native surfaces use the same presentation preferences and font assets as Flutter. */
final class PocketAppearance {
    final boolean dark;
    final int paper, surface, ink, text, line, primary, onPrimary, card, cardText, error, errorSurface;
    final float scale;
    private final String ui;
    private final Typeface face;

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences("presentation", Context.MODE_PRIVATE);
    }

    static boolean isDark(Context context) {
        String theme = prefs(context).getString("theme", "system");
        if ("dark".equals(theme)) return true;
        if ("light".equals(theme)) return false;
        int mode = context.getResources().getConfiguration().uiMode;
        return (mode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
    }

    private static float readScale(Context context) {
        try {
            float size = Float.parseFloat(prefs(context).getString("size", "16"));
            if (Float.isFinite(size)) return Math.max(14f, Math.min(22f, size)) / 16f;
        } catch (NumberFormatException ignored) { }
        return 1f;
    }

    PocketAppearance(Context context) {
        dark = isDark(context);
        ui = prefs(context).getString("ui", "Noto");
        scale = readScale(context);
        face = loadFace(context, ui);
        paper = dark ? 0xff101a21 : 0xfff4f6fa;
        surface = dark ? 0xff19272f : 0xffffffff;
        ink = dark ? 0xffe6eef3 : 0xff122439;
        text = dark ? 0xffbfd0df : 0xff51667a;
        line = dark ? 0xff354851 : 0xffe0e7eb;
        primary = dark ? 0xff80e6c9 : 0xff087866;
        onPrimary = dark ? 0xff07382f : 0xffffffff;
        card = dark ? 0xff19353a : 0xffe0f5ee;
        cardText = dark ? 0xffbfd0df : 0xff425f61;
        error = dark ? 0xffffb4ab : 0xffa33532;
        errorSurface = dark ? 0xff512728 : 0xffffedeb;
    }

    boolean matches(Context context) {
        return dark == isDark(context) && scale == readScale(context)
                && ui.equals(prefs(context).getString("ui", "Noto"));
    }

    private static Typeface loadFace(Context context, String family) {
        String file = switch (family) {
            case "system" -> null;
            case "Hei" -> "LXGWNeoXiHei.ttf";
            case "Wen" -> "LXGWWenKai-Regular.ttf";
            case "Maple" -> "MapleMono-NF-CN-Regular.ttf";
            case "IPA" -> "ipaexg.ttf";
            default -> "NotoSansSC-VF.ttf";
        };
        if (file == null) return Typeface.DEFAULT;
        try {
            return Typeface.createFromAsset(context.getAssets(), "flutter_assets/fonts/" + file);
        } catch (RuntimeException unavailable) {
            return Typeface.DEFAULT;
        }
    }

    void style(TextView view, int size, int color, boolean bold) {
        view.setTextColor(color);
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, size * scale);
        view.setTypeface(face, bold ? Typeface.BOLD : Typeface.NORMAL);
    }

    // A platform PopupMenu has no TextView API. Apply the same metrics to each title.
    CharSequence menuTitle(Context context, String title) {
        float px = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 16 * scale,
                context.getResources().getDisplayMetrics());
        SpannableString styled = new SpannableString(title);
        styled.setSpan(new MetricAffectingSpan() {
            private void apply(TextPaint paint) {
                paint.setTypeface(face);
                paint.setTextSize(px);
                paint.setColor(ink);
            }
            @Override public void updateMeasureState(TextPaint paint) { apply(paint); }
            @Override public void updateDrawState(TextPaint paint) { apply(paint); }
        }, 0, styled.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        return styled;
    }

    static void applyBars(Activity activity) {
        applyBars(activity.getWindow(), isDark(activity));
    }

    static void applyBars(Window window, boolean dark) {
        int paper = dark ? 0xff101a21 : 0xfff4f6fa;
        window.setStatusBarColor(paper);
        window.setNavigationBarColor(paper);
        View decor = window.getDecorView();
        int icons = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        int flags = decor.getSystemUiVisibility();
        decor.setSystemUiVisibility(dark ? flags & ~icons : flags | icons);
    }
}
