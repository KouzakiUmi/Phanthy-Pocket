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

/** Native surfaces use the same five palettes, presentation preferences and font assets as Flutter. */
final class PocketAppearance {
    final boolean dark;
    final int paper, surface, ink, text, line, primary, onPrimary, card, cardText, error, errorSurface;
    final float scale;
    private final String ui;
    private final String palette;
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

    private static String readPalette(Context context) {
        String value = prefs(context).getString("palette", "jade");
        return switch (value) {
            case "mist", "native", "dusk", "zhuyue" -> value;
            default -> "jade";
        };
    }

    private static float readScale(Context context) {
        try {
            float size = Float.parseFloat(prefs(context).getString("size", "16"));
            if (Float.isFinite(size)) return Math.max(14f, Math.min(22f, size)) / 16f;
        } catch (NumberFormatException ignored) { }
        return 1f;
    }

    private static int paperColor(String palette, boolean dark) {
        return switch (palette) {
            case "mist" -> dark ? 0xff191d26 : 0xffeff4fc;
            case "native" -> dark ? 0xff1c1b1a : 0xfffaf9f5;
            case "dusk" -> dark ? 0xff1b1924 : 0xfff5f3fa;
            case "zhuyue" -> dark ? 0xff121316 : 0xfff5f5f6;
            default -> dark ? 0xff131b20 : 0xfff3f7f6;
        };
    }

    PocketAppearance(Context context) {
        dark = isDark(context);
        palette = readPalette(context);
        ui = prefs(context).getString("ui", "Noto");
        scale = readScale(context);
        face = loadFace(context, ui);
        paper = paperColor(palette, dark);
        switch (palette) {
            case "mist" -> {
                surface = dark ? 0xff212631 : 0xfffafcff;
                ink = dark ? 0xffe6e9f0 : 0xff1e232e;
                text = dark ? 0xffa3aab8 : 0xff545d6e;
                line = dark ? 0xff323845 : 0xffd7dfec;
                primary = dark ? 0xff8aa4ff : 0xff3e5ce0;
                onPrimary = dark ? 0xff121f4a : 0xffffffff;
                card = dark ? 0xff232d44 : 0xffe3ecfd;
                cardText = dark ? 0xffb8c2d8 : 0xff43506b;
                error = dark ? 0xffffaea7 : 0xffb33632;
                errorSurface = dark ? 0xff4a2628 : 0xffffecea;
            }
            case "native" -> {
                surface = dark ? 0xff242321 : 0xffffffff;
                ink = dark ? 0xffebe7df : 0xff1d1b16;
                text = dark ? 0xffa7a095 : 0xff645e53;
                line = dark ? 0xff383530 : 0xffe3ddd1;
                primary = dark ? 0xffe4896b : 0xffb64e2d;
                onPrimary = dark ? 0xff3b190d : 0xffffffff;
                card = dark ? 0xff332620 : 0xfff5eae3;
                cardText = dark ? 0xffd0c3ba : 0xff5d4c42;
                error = dark ? 0xffffaea4 : 0xffb53628;
                errorSurface = dark ? 0xff4a2521 : 0xfffcefec;
            }
            case "dusk" -> {
                surface = dark ? 0xff23202e : 0xfffcfbff;
                ink = dark ? 0xffeae7f2 : 0xff231e2e;
                text = dark ? 0xffaba3bc : 0xff5f576e;
                line = dark ? 0xff3a3548 : 0xffdfd9eb;
                primary = dark ? 0xffbca5eb : 0xff6b529e;
                onPrimary = dark ? 0xff281945 : 0xffffffff;
                card = dark ? 0xff312844 : 0xffebe3fa;
                cardText = dark ? 0xffc9bedb : 0xff53456b;
                error = dark ? 0xffffa9b4 : 0xffae3446;
                errorSurface = dark ? 0xff4a2430 : 0xfffdeef0;
            }
            case "zhuyue" -> {
                surface = dark ? 0xff1b1d22 : 0xffffffff;
                ink = dark ? 0xffebedf0 : 0xff16181d;
                text = dark ? 0xff9ba1ae : 0xff5b606b;
                line = dark ? 0xff2f333c : 0xffdcdfe4;
                primary = dark ? 0xffd4dae5 : 0xff2b303a;
                onPrimary = dark ? 0xff15181e : 0xffffffff;
                card = dark ? 0xff262a32 : 0xffeaecef;
                cardText = dark ? 0xffc2c8d4 : 0xff4c515c;
                error = dark ? 0xffffa8a0 : 0xffb3322e;
                errorSurface = dark ? 0xff482524 : 0xfffceeed;
            }
            default -> {
                surface = dark ? 0xff1a242b : 0xffffffff;
                ink = dark ? 0xffe4ecef : 0xff152427;
                text = dark ? 0xff9baeb8 : 0xff4f6469;
                line = dark ? 0xff2c3b44 : 0xffd6e2e0;
                primary = dark ? 0xff73dfc2 : 0xff0a7866;
                onPrimary = dark ? 0xff07342b : 0xffffffff;
                card = dark ? 0xff183135 : 0xffdff3ec;
                cardText = dark ? 0xffb5cdd6 : 0xff3e5a5c;
                error = dark ? 0xffffa8a0 : 0xffa8322e;
                errorSurface = dark ? 0xff4a2628 : 0xffffedeb;
            }
        }
    }

    boolean matches(Context context) {
        return dark == isDark(context) && scale == readScale(context)
                && palette.equals(readPalette(context))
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
        applyBars(activity.getWindow(), isDark(activity), readPalette(activity));
    }

    static void applyBars(Window window, boolean dark) {
        applyBars(window, dark, "jade");
    }

    static void applyBars(Window window, boolean dark, String palette) {
        int paper = paperColor(palette, dark);
        window.setStatusBarColor(paper);
        window.setNavigationBarColor(paper);
        View decor = window.getDecorView();
        int icons = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        int flags = decor.getSystemUiVisibility();
        decor.setSystemUiVisibility(dark ? flags & ~icons : flags | icons);
    }
}
