package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.app.Dialog;
import android.graphics.drawable.ColorDrawable;
import android.os.Bundle;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.webkit.WebBackForwardList;
import android.webkit.WebHistoryItem;
import android.webkit.WebView;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.LinearLayout;
import android.widget.TextView;

import static android.view.ViewGroup.LayoutParams.MATCH_PARENT;

/** A separate window above the live Flutter session. No Activity handoff. */
final class WebPanel extends Dialog {
    private final Activity owner;
    private final LocalPage page;
    private final String directory;
    private final String sessionID;
    private WebView web;
    private String failure;
    private WebChoice choice;
    private java.util.Map<String,Object> selected;
    private boolean returning;
    java.util.Map<String,Object> choiceResult(){ return selected; }
    private LinearLayout body, nav;
    private TextView title, loading;
    private ImageButton back, reload, settings;

    WebPanel(Activity owner, LocalPage page, String directory, String sessionID, Object selection) {
        super(owner, PocketAppearance.isDark(owner) ? R.style.PocketDark : R.style.Pocket);
        this.owner = owner;
        this.page = page;
        this.directory = directory;
        this.sessionID = sessionID;
        if(directory!=null&&(selection!=null||sessionID!=null)){
            try{choice=new WebChoice(owner,page,directory,sessionID,selection);}
            catch(java.io.IOException ignored){choice=null;}
        }
        setCanceledOnTouchOutside(false);
    }

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        Window window = getWindow();
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                | WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN);
        body = new LinearLayout(getContext());
        body.setOrientation(LinearLayout.VERTICAL);
        nav = new LinearLayout(getContext());
        nav.setGravity(Gravity.CENTER_VERTICAL);
        int size = Math.round(48 * getContext().getResources().getDisplayMetrics().density);
        back = button(R.drawable.desk_back, "返回应用", v -> dismiss());
        nav.addView(back, size, size);
        title = new TextView(getContext());
        title.setText("Phanthy Code 网页版");
        title.setSingleLine(true);
        title.setEllipsize(TextUtils.TruncateAt.END);
        title.setGravity(Gravity.CENTER);
        nav.addView(title, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        settings = button(R.drawable.desk_settings, "网页设置", v -> settings(web));
        nav.addView(settings, size, size);
        reload = button(R.drawable.desk_reload, "重新载入", v -> {
            if (web != null && web.getVisibility() == View.VISIBLE) web.reload();
        });
        nav.addView(reload, size, size);
        body.addView(nav, MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);

        FrameLayout content = new FrameLayout(getContext());
        loading = new TextView(getContext());
        loading.setText("正在打开网页…");
        loading.setGravity(Gravity.CENTER);
        loading.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        content.addView(loading, MATCH_PARENT, MATCH_PARENT);
        web = page.view(owner, message -> window.getDecorView().post(() -> {
            if (isShowing()) {
                failure = message;
                dismiss();
            }
        }), directory, sessionID,choice);
        content.addView(web, MATCH_PARENT, MATCH_PARENT);
        body.addView(content, new LinearLayout.LayoutParams(MATCH_PARENT, 0, 1));
        setContentView(body);
        window.setLayout(MATCH_PARENT, MATCH_PARENT);
        refreshAppearance();
    }

    void refreshAppearance() {
        if (body == null) return;
        PocketAppearance look = new PocketAppearance(owner);
        getWindow().setBackgroundDrawable(new ColorDrawable(look.paper));
        PocketAppearance.applyBars(getWindow(), look.dark);
        body.setBackgroundColor(look.paper);
        nav.setBackgroundColor(look.paper);
        back.setColorFilter(look.ink);
        settings.setColorFilter(look.ink);
        reload.setColorFilter(look.ink);
        look.style(title, 15, look.ink, true);
        look.style(loading, 16, look.text, false);
    }

    // Codeo's settings are a dialog. Invoke its own user-facing Ctrl+, shortcut.
    static void settings(WebView view) {
        if (view == null || !view.isShown()) return;
        view.requestFocus();
        long now = android.os.SystemClock.uptimeMillis();
        int ctrl = android.view.KeyEvent.META_CTRL_ON | android.view.KeyEvent.META_CTRL_LEFT_ON;
        for (int action : new int[]{android.view.KeyEvent.ACTION_DOWN, android.view.KeyEvent.ACTION_UP}) {
            view.dispatchKeyEvent(new android.view.KeyEvent(now, now, action,
                    android.view.KeyEvent.KEYCODE_COMMA, 0, ctrl));
        }
    }

    private ImageButton button(int image, String label, View.OnClickListener action) {
        ImageButton button = new ImageButton(getContext());
        TypedValue ripple = new TypedValue();
        getContext().getTheme().resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, ripple, true);
        button.setBackgroundResource(ripple.resourceId);
        button.setImageResource(image);
        button.setContentDescription(label);
        button.setTooltipText(label);
        button.setOnClickListener(action);
        return button;
    }

    @Override public void onBackPressed() {
        // The hidden Basic-auth bootstrap must never be a back destination,
        // including a gesture while the first document is still loading.
        if (web != null && web.getVisibility() == View.VISIBLE && web.canGoBack()) {
            WebBackForwardList history = web.copyBackForwardList();
            int index = history.getCurrentIndex();
            WebHistoryItem previous = index > 0 ? history.getItemAtIndex(index - 1) : null;
            if (previous != null && page.uiHistory(previous.getUrl())) {
                web.goBack();
                return;
            }
        }
        dismiss();
    }

    String failure() {
        return failure;
    }

    @Override public void dismiss(){
        if(returning)return;
        returning=true;
        if(choice!=null&&failure==null&&web!=null&&web.getVisibility()==View.VISIBLE
                &&isShowing()&&!owner.isFinishing()&&!owner.isDestroyed()){
            choice.read(web,selection->{
                selected=selection;
                super.dismiss();
            });
        }else super.dismiss();
    }
    void closeImmediately(){
        returning=true;
        if(choice!=null)choice.close();
        super.dismiss();
        release();
    }
    @Override protected void onStop() {
        release();
        super.onStop();
    }

    void release() {
        if(choice!=null)choice.close();
        WebView old = web;
        web = null;
        if (old == null) return;
        old.stopLoading();
        if (old.getParent() instanceof ViewGroup parent) parent.removeView(old);
        old.destroy();
    }
}
