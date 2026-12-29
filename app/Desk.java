package io.github.kouzakiumi.pcldesk;

import android.app.*;
import android.content.*;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.*;
import android.graphics.drawable.*;
import android.net.Uri;
import android.os.*;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.webkit.WebView;
import android.widget.*;
import java.util.concurrent.*;

public final class Desk extends Activity {
    private static final int MATCH=-1, WRAP=-2;
    private PocketAppearance look;
    private ScrollView desk;
    private LinearLayout webFrame;
    private AlertDialog dialog;
    private TextView dialogTitle;
    private LinearLayout updateBody;
    private boolean updateDialogOpen;
    private final AppUpdater.Listener updateListener = this::onUpdateState;
    private PopupMenu menu;
    private boolean shared, waiting, starting;
    private String selectedProgram;
    private final ExecutorService checks=Executors.newSingleThreadExecutor();
    private final Runnable observer=this::refresh;
    private LocalPage session, displaying;
    private WebView web;
    private String notice;
    private int sequence;
    private EditText secret;
    private Host secretOwner;
    private Host progressOwner;
    private TextView progressText;

    private int dp(int n){return Math.round(getResources().getDisplayMetrics().density*n);}
    private boolean narrow(){
        Configuration config=getResources().getConfiguration();
        return config.screenWidthDp < 350 || config.fontScale*look.scale > 1.15f;
    }
    private LinearLayout box(boolean row){
        LinearLayout v=new LinearLayout(this);
        v.setOrientation(row?LinearLayout.HORIZONTAL:LinearLayout.VERTICAL);
        if(row)v.setGravity(Gravity.CENTER_VERTICAL);
        return v;
    }
    private void pad(View v,int x,int y){v.setPadding(dp(x),dp(y),dp(x),dp(y));}
    private GradientDrawable rect(int color,int radius){
        GradientDrawable d=new GradientDrawable(); d.setColor(color); d.setCornerRadius(dp(radius));return d;
    }
    private GradientDrawable rectBorder(int color,int strokeColor,int radius){
        GradientDrawable d=rect(color,radius); d.setStroke(Math.max(1,dp(1)),strokeColor);return d;
    }
    private TextView pill(String s,int fg,int bg){
        TextView v=label(s,11,fg,true);
        v.setBackground(rectBorder(bg,look.line,99));
        v.setPadding(dp(8),dp(2),dp(8),dp(2));
        return v;
    }
    private void tap(View v,int color,int radius,Runnable action){
        boolean dark=color==look.primary?!look.dark:look.dark;
        v.setBackground(new RippleDrawable(ColorStateList.valueOf(dark?0x28ffffff:0x1e087866),
                rect(color,radius),rect(Color.WHITE,radius)));
        v.setFocusable(true);
        v.setOnClickListener(view->action.run());
    }
    private TextView label(String s,int size,int color,boolean bold){
        TextView v=new TextView(this);
        v.setText(s);look.style(v,size,color,bold);
        v.setIncludeFontPadding(false);v.setLineSpacing(dp(3),1);
        return v;
    }
    private ImageView icon(int res,int color){
        ImageView v=new ImageView(this);v.setImageResource(res);
        if(color!=0)v.setColorFilter(color);
        v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        return v;
    }
    private View actionIcon(int res,String description,Runnable action){
        ImageButton v=new ImageButton(this);
        v.setImageResource(res);v.setColorFilter(look.ink);
        v.setContentDescription(description);v.setTooltipText(description);
        v.setStateListAnimator(null);tap(v,Color.TRANSPARENT,24,action);pad(v,12,12);
        return v;
    }
    private void add(LinearLayout parent,View child,int gap){
        boolean row=parent.getOrientation()==LinearLayout.HORIZONTAL;
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(row?0:MATCH,WRAP,row?1:0);
        if(row)p.setMarginStart(dp(gap));else p.topMargin=dp(gap);
        parent.addView(child,p);
    }
    private void horizontal(LinearLayout row,View child,int width,int height,int gap){
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(width>0?dp(width):width,height>0?dp(height):height);
        lp.setMarginStart(dp(gap));row.addView(child,lp);
    }
    private LinearLayout panel(LinearLayout parent,int color,int top){
        LinearLayout v=box(false);v.setBackground(rectBorder(color,look.line,22));pad(v,18,18);
        add(parent,v,top);return v;
    }
    private void button(LinearLayout parent,String title,int fg,int bg,int top,int res,Runnable action){
        if(res!=0){
            LinearLayout row=box(true);
            row.setGravity(Gravity.CENTER);row.setMinimumHeight(dp(52));
            tap(row,bg,15,action);pad(row,12,10);
            horizontal(row,icon(res,fg),21,21,0);
            horizontal(row,label(title,16,fg,true),WRAP,WRAP,8);
            add(parent,row,top);return;
        }
        Button v=new Button(this);
        v.setText(title);v.setAllCaps(false);look.style(v,16,fg,true);
        v.setStateListAnimator(null);v.setElevation(0);
        v.setMinWidth(0);v.setMinimumWidth(0);v.setMinHeight(dp(52));v.setMinimumHeight(dp(52));
        tap(v,bg,15,action);pad(v,14,11);
        add(parent,v,top);
    }
    private void primary(LinearLayout parent,String label,Runnable callback){
        button(parent,label,look.onPrimary,look.primary,14,0,callback);
    }
    private EditText entry(LinearLayout parent,String hint){
        EditText e=new EditText(this);
        e.setSingleLine(true);
        e.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        e.setImeOptions(EditorInfo.IME_ACTION_DONE|EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        e.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        e.setSaveEnabled(false);e.setHint(hint);look.style(e,15,look.ink,false);e.setMinHeight(dp(54));
        e.setHintTextColor(look.text);e.setTextDirection(View.TEXT_DIRECTION_LTR);
        e.setBackground(rect(look.paper,13));pad(e,13,12);
        e.setOnFocusChangeListener((v,focused)->{
            GradientDrawable bg=rect(look.paper,13);bg.setStroke(dp(focused?2:1),focused?look.primary:look.line);v.setBackground(bg);
        });
        add(parent,e,14);secret=e;secretOwner=Host.live;return e;
    }
    private void submitOnDone(EditText input,Runnable action){
        input.setOnEditorActionListener((v,id,event)->{
            if(id!=EditorInfo.IME_ACTION_DONE)return false;
            action.run();return true;
        });
    }
    @Override protected void onCreate(Bundle state){
        look=new PocketAppearance(this);
        setTheme(look.dark?R.style.PocketDark:R.style.Pocket);
        super.onCreate(state);
        PocketAppearance.applyBars(this);
        SharedPreferences settings=getSharedPreferences("local",MODE_PRIVATE);
        selectedProgram=settings.getString("program","codeo");
        if(!"claude".equals(selectedProgram)&&!"codex".equals(selectedProgram))selectedProgram="codeo";
        if(Host.status.isEmpty())Host.status=settings.getString("last","");
        shared=state!=null&&state.getBoolean("shared")&&Host.live==null;
        if((state!=null&&state.getBoolean("workspaceOpened")) ||
                getIntent().getBooleanExtra(TaskNotices.FROM_NOTICE,false)) notice="";
        Host.changed=observer;
        AppUpdater.addListener(updateListener);
        AppUpdater.maybeAutoCheck(this);
        refresh();
    }
    @Override protected void onResume(){
        super.onResume();
        TaskNotices.clear(this);
        if(!look.matches(this))updateAppearance();
    }
    @Override public void onConfigurationChanged(Configuration config){
        super.onConfigurationChanged(config);
        updateAppearance();
    }
    private void updateAppearance(){
        if(isFinishing()||isDestroyed())return;
        if(menu!=null)menu.dismiss();
        look=new PocketAppearance(this);
        setTheme(look.dark?R.style.PocketDark:R.style.Pocket);
        getWindow().setBackgroundDrawable(new ColorDrawable(look.paper));
        PocketAppearance.applyBars(this);
        if(webFrame!=null){
            // Leave the page attached so history, login and input all survive.
            webFrame.setBackgroundColor(look.paper);
            webFrame.removeViewAt(0);
            webFrame.addView(webToolbar(),0,new LinearLayout.LayoutParams(MATCH,WRAP));
        }else home(true);
        styleDialog();
    }
    @Override protected void onSaveInstanceState(Bundle out){
        super.onSaveInstanceState(out);out.putBoolean("shared",shared);
        out.putBoolean("workspaceOpened",notice!=null&&Host.live!=null&&Host.live.page!=null);
    }
    private void refresh(){
        if(isFinishing()||isDestroyed())return;
        Host h=Host.live;
        if(h!=null){shared=false;starting=false;}
        LocalPage next=shared?session:(h==null?null:h.page);
        if(displaying!=null&&displaying!=next)closeWeb();
        if(web!=null)return;
        if(next!=null&&notice==null&&!waiting){openWorkspace(next);return;}
        if(h!=null&&h==progressOwner&&next==null&&h.uri==null&&progressText!=null){
            progressText.setText(Host.status);return;
        }
        if(h==null&&!shared)notice=null;
        home();
    }
    private void clearSecret(){
        if(secret!=null){secret.setText("");secret=null;secretOwner=null;}
    }
    private void shortcut(LinearLayout bar,String caption,String route){
        TextView v=label(caption,14,look.primary,true);v.setGravity(Gravity.CENTER);
        v.setMinWidth(dp(48));v.setMinHeight(dp(48));pad(v,5,6);
        tap(v,Color.TRANSPARENT,14,()->Space.open(this,null,shared,route));
        horizontal(bar,v,WRAP,WRAP,0);
    }
    private void toolbar(LinearLayout root,boolean idle){
        LinearLayout bar=box(true);
        if(!narrow())horizontal(bar,icon(R.drawable.pocket,0),37,37,0);
        LinearLayout brand=box(false);
        TextView name=label("Phanthy Pocket",19,look.ink,true);
        name.setMaxLines(1);
        name.setAutoSizeTextTypeUniformWithConfiguration(11,Math.round(19*look.scale),1,android.util.TypedValue.COMPLEX_UNIT_SP);
        add(brand,name,0);
        add(brand,label(BuildConfig.VERSION_NAME+"  测试版",11,look.text,false),1);
        add(bar,brand,narrow()?0:10);
        if(idle){
            shortcut(bar,"账号","/account");
            shortcut(bar,"设置","/settings");
        } else if (shared ? session!=null : Host.live!=null && Host.live.page!=null) {
            horizontal(bar,actionIcon(R.drawable.desk_settings,"工作区设置",()->{
                Host host=Host.live;
                LocalPage current=shared?session:(host==null?null:host.page);
                if(current!=null)Space.open(this,current,shared,"/settings");
            }),48,48,0);
        }
        ImageButton overflow=new ImageButton(this);
        overflow.setImageResource(R.drawable.desk_more);overflow.setColorFilter(look.ink);
        overflow.setContentDescription("更多操作");overflow.setTooltipText("更多操作");
        overflow.setStateListAnimator(null);
        tap(overflow,Color.TRANSPARENT,24,()->{
            menu=new PopupMenu(this,overflow,Gravity.END);
            menu.setOnDismissListener(closed->{if(menu==closed)menu=null;});
            menu.getMenu().add(0,1,0,look.menuTitle(this,"运行环境与说明"));
            menu.getMenu().add(0,3,1,look.menuTitle(this,"检查更新"));
            if(idle&&!shared)menu.getMenu().add(0,2,2,look.menuTitle(this,"退出 PCL 登录"));
            menu.setOnMenuItemClickListener(item->{
                if(item.getItemId()==2)confirmLogout();
                else if(item.getItemId()==3)showUpdateDialog(true);
                else about();
                return true;
            });menu.show();
        });
        pad(overflow,12,12);horizontal(bar,overflow,48,48,2);add(root,bar,0);
    }
    private void prompt(String title,String body,String confirm,DialogInterface.OnClickListener action){
        dialogTitle=label(title,19,look.ink,true);
        dialogTitle.setPadding(dp(24),dp(20),dp(24),dp(6));
        AlertDialog.Builder builder=new AlertDialog.Builder(this)
            .setCustomTitle(dialogTitle).setMessage(body).setPositiveButton(confirm,action);
        if(action!=null)builder.setNegativeButton("取消",null);
        dialog=builder.create();
        dialog.setOnDismissListener(closed->{
            if(dialog==closed){dialog=null;dialogTitle=null;updateBody=null;updateDialogOpen=false;}
        });
        dialog.show();
        styleDialog();
    }
    private void styleDialog(){
        if(dialog==null||!dialog.isShowing())return;
        dialog.getWindow().setBackgroundDrawable(rect(look.surface,20));
        look.style(dialogTitle,19,look.ink,true);
        TextView message=dialog.findViewById(android.R.id.message);
        if(message!=null)look.style(message,16,look.text,false);
        Button yes=dialog.getButton(AlertDialog.BUTTON_POSITIVE);
        Button no=dialog.getButton(AlertDialog.BUTTON_NEGATIVE);
        if(yes!=null)look.style(yes,16,no!=null&&no.isShown()?look.error:look.primary,true);
        if(no!=null)look.style(no,16,look.primary,true);
    }
    private void about(){
        String body=shared
            ?"在 DSH Go 本机终端或 Termux 的 Ubuntu 中运行配套脚本，启动 Phanthy Code。服务开始监听后，将 PCLO 配对串粘贴到这里。\n\n宿主已有官方程序时，可以在共享终端运行 bash pcl-share.sh claude 或 bash pcl-share.sh codex。关闭宿主后，连接会结束。"
            :"Ubuntu 24.04 · ARM64 · tawcroot\n/root/workspace\n\n需要 Android 10 及以上。首次运行会安装独立环境（单进程 seccomp/SIGSYS 启动器）。卸载会移除本机项目和登录记录。要复用 DSH Go 的文件，请切换到共享环境。\n\n官方启动命令\npcl phanthy-codeo serve\npcl claude\npcl codex\n\n登录、模型访问和计费由官方服务处理。";
        prompt(shared?"如何连接共享环境":"Phanthy Pocket "+BuildConfig.VERSION_NAME+" · 测试版",body,"知道了",null);
    }
    private void confirmLogout(){
        prompt("退出本机 PCL 账号？","官方 PCL 将清除独立环境的本地登录状态。","退出",(d,i)->startTask("logout"));
    }
    private void mode(LinearLayout row,boolean external){
        boolean selected=shared==external;
        LinearLayout item=box(true);item.setGravity(Gravity.CENTER);
        item.setMinimumHeight(dp(48));
        tap(item,selected?look.surface:Color.TRANSPARENT,13,()->{
            if(shared!=external)switchMode(external);
        });
        if(selected)item.setElevation(dp(1));
        int color=selected?look.primary:look.text;
        if(!narrow())horizontal(item,icon(external?R.drawable.desk_link:R.drawable.desk_local,color),19,19,0);
        TextView name=label(external?"共享环境":"独立运行",15,color,selected);
        name.setGravity(Gravity.CENTER);horizontal(item,name,WRAP,WRAP,narrow()?0:7);
        item.setSelected(selected);add(row,item,external?4:0);
    }
    private void modes(LinearLayout root){
        LinearLayout row=box(true);row.setBackground(rectBorder(look.surface,look.line,18));pad(row,4,4);
        mode(row,false);mode(row,true);add(root,row,14);
    }
    private boolean problem(String text){
        return text.matches("(?s).*(?:失败|未通过|未接受|未确认|无法|超时|被拒绝|已失效|未收到|异常|不匹配|已阻止|缺失|错误|拒绝访问|\\b(?:SIG[A-Z]+|FAIL[0-9]+|TIMEOUT|OTHER|E[A-Z]{2,16})\\b).*");
    }
    private void feedback(LinearLayout root,String message,boolean error){
        if(message==null||message.isEmpty())return;
        int color=error?look.error:look.primary;
        LinearLayout v=box(true);v.setBackground(rect(error?look.errorSurface:look.card,15));pad(v,14,13);
        horizontal(v,icon(error?R.drawable.desk_error:R.drawable.desk_done,color),21,21,0);
        TextView text=label(message,14,color,false);
        text.setAccessibilityLiveRegion(error?View.ACCESSIBILITY_LIVE_REGION_ASSERTIVE:View.ACCESSIBILITY_LIVE_REGION_POLITE);
        add(v,text,10);add(root,v,14);
    }
    private void program(LinearLayout parent,String id,String title,String detail){
        boolean selected=selectedProgram.equals(id);
        LinearLayout option=box(true);option.setMinimumHeight(dp(50));
        int color=selected?look.primary:look.line;
        int background=selected?look.surface:look.card;
        tap(option,background,14,()->{
            if(selectedProgram.equals(id))return;
            selectedProgram=id;
            getSharedPreferences("local",MODE_PRIVATE).edit().putString("program",id).apply();
            home();
        });
        GradientDrawable outline=rect(Color.TRANSPARENT,14);
        outline.setStroke(dp(selected?2:1),color);option.setForeground(outline);
        option.setSelected(selected);pad(option,14,9);
        ImageView check=icon(R.drawable.desk_done,selected?look.onPrimary:Color.TRANSPARENT);
        GradientDrawable ring=rect(selected?look.primary:Color.TRANSPARENT,10);
        if(!selected)ring.setStroke(dp(1),look.cardText);
        check.setBackground(ring);pad(check,2,2);horizontal(option,check,19,19,0);
        TextView description=label(detail,13,selected?look.primary:look.cardText,false);
        if(narrow()){
            LinearLayout words=box(false);
            add(words,label(title,15,look.ink,true),0);add(words,description,3);
            add(option,words,12);
        }else{
            add(option,label(title,15,look.ink,true),12);
            horizontal(option,pill(detail,selected?look.primary:look.cardText,selected?look.card:look.surface),WRAP,WRAP,6);
        }
        add(parent,option,parent.getChildCount()==0?0:7);
    }
    private void launchProgram(){
        if(Host.live!=null||waiting||starting)return;
        if("claude".equals(selectedProgram))Space.open(this,null,false,"/claude");
        else if("codex".equals(selectedProgram))Space.open(this,null,false,"/codex");
        else startTask("codeo");
    }
    private void actionRow(LinearLayout group,int iconId,String title,String detail,Runnable action){
        if(group.getChildCount()>0){
            View line=new View(this);line.setBackgroundColor(look.line);
            LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(MATCH,1);
            p.leftMargin=dp(59);p.rightMargin=dp(16);group.addView(line,p);
        }
        LinearLayout row=box(true);tap(row,Color.TRANSPARENT,17,action);
        row.setMinimumHeight(dp(59));pad(row,14,9);
        ImageView image=icon(iconId,look.primary);image.setBackground(rect(look.card,11));pad(image,7,7);
        horizontal(row,image,34,34,0);
        if(narrow()){
            LinearLayout words=box(false);
            add(words,label(title,15,look.ink,true),0);add(words,label(detail,12,look.text,false),3);
            add(row,words,12);
        }else{
            add(row,label(title,15,look.ink,true),12);
            horizontal(row,label(detail,13,look.text,false),WRAP,WRAP,5);
        }
        horizontal(row,icon(R.drawable.desk_arrow,look.text),17,17,5);add(group,row,0);
    }
    private void onUpdateState(java.util.Map<String,Object> ignored){
        runOnUiThread(()->{
            if(isFinishing()||isDestroyed())return;
            if(updateDialogOpen && updateBody!=null && dialog!=null && dialog.isShowing()){
                renderUpdateBody(AppUpdater.currentSnapshot(this));
            } else if(web==null && Host.live==null && !waiting && !starting && session==null){
                home(true);
            }
        });
    }
    private String updateBadgeText(java.util.Map<String,Object> snap){
        String s=String.valueOf(snap.get("state"));
        String tag=String.valueOf(snap.get("tag"));
        return switch(s){
            case "ready" -> "已下载待安装";
            case "downloading" -> "正在下载更新";
            case "verifying" -> "正在校验";
            case "signatureMismatch" -> "签名不一致";
            case "available" -> tag.isEmpty()?"发现新版本":"发现 "+tag;
            case "upToDate" -> "已是最新";
            default -> "v"+BuildConfig.VERSION_NAME+" · GitHub";
        };
    }
    private String formatMb(long bytes){
        return String.format(java.util.Locale.ROOT,"%.1f MB",Math.max(0L,bytes)/1048576.0);
    }
    private void openUpdateLink(String raw){
        String target=UpdateCheck.isAllowedReleasePageUrl(raw)?raw:UpdateCheck.RELEASES_PAGE;
        try{startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(target)).addCategory(Intent.CATEGORY_BROWSABLE));}
        catch(ActivityNotFoundException missing){toast("没有找到系统浏览器");}
    }
    private void showUpdateDialog(boolean autoCheckIfIdle){
        java.util.Map<String,Object> snap=AppUpdater.currentSnapshot(this);
        if(autoCheckIfIdle && "idle".equals(snap.get("state"))){
            AppUpdater.checkNow(this,null);
            snap=AppUpdater.currentSnapshot(this);
        }
        if(dialog!=null)dialog.dismiss();
        updateDialogOpen=true;
        dialogTitle=label("在线更新",19,look.ink,true);
        dialogTitle.setPadding(dp(24),dp(20),dp(24),dp(6));
        ScrollView scroller=new ScrollView(this);
        updateBody=box(false);
        pad(updateBody,24,6);
        scroller.addView(updateBody);
        renderUpdateBody(snap);
        dialog=new AlertDialog.Builder(this)
            .setCustomTitle(dialogTitle)
            .setView(scroller)
            .setPositiveButton("关闭",null)
            .create();
        dialog.setOnDismissListener(closed->{
            if(dialog==closed){dialog=null;dialogTitle=null;updateBody=null;updateDialogOpen=false;}
        });
        dialog.show();
        styleDialog();
    }
    private void renderUpdateBody(java.util.Map<String,Object> snap){
        if(updateBody==null)return;
        updateBody.removeAllViews();
        String s=String.valueOf(snap.get("state"));
        String cur=String.valueOf(snap.get("currentVersion"));
        String tag=String.valueOf(snap.get("tag"));
        String notes=String.valueOf(snap.get("notes"));
        String sha=String.valueOf(snap.get("sha256"));
        String err=String.valueOf(snap.get("error"));
        String url=String.valueOf(snap.get("releaseUrl"));
        long dl=snap.get("downloadedBytes") instanceof Number n?n.longValue():0L;
        long total=snap.get("totalBytes") instanceof Number n?n.longValue():0L;
        add(updateBody,label("当前版本 v"+cur+(tag.isEmpty()||"upToDate".equals(s)?"":"  →  "+tag),14,look.text,false),0);
        if("checking".equals(s)||"verifying".equals(s)){
            add(updateBody,label("checking".equals(s)?"正在连接 GitHub 检查最新版本…":"正在校验 SHA-256 与安装包签名…",15,look.ink,false),12);
            ProgressBar bar=new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
            bar.setIndeterminate(true);bar.setIndeterminateTintList(ColorStateList.valueOf(look.primary));
            add(updateBody,bar,12);
        }else if("downloading".equals(s)){
            int pct=total>0?(int)Math.min(100,dl*100/total):0;
            add(updateBody,label("正在下载 "+tag+" · "+pct+"%（"+formatMb(dl)+" / "+formatMb(total)+"）",14,look.ink,true),12);
            ProgressBar bar=new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
            bar.setMax(100);bar.setIndeterminate(total<=0);bar.setProgress(pct);
            bar.setProgressTintList(ColorStateList.valueOf(look.primary));
            add(updateBody,bar,10);
            button(updateBody,"取消下载",look.error,look.errorSurface,14,0,AppUpdater::cancelDownload);
        }else if("available".equals(s)){
            String meta="大小 "+formatMb(total)+(sha.length()>=12?" · SHA-256 "+sha.substring(0,12):"");
            add(updateBody,label(meta,12,look.primary,true),10);
            if(!notes.isEmpty()){
                TextView body=label(notes.length()>1500?notes.substring(0,1500)+"…":notes,13,look.text,false);
                body.setBackground(rectBorder(look.card,look.line,12));pad(body,12,10);
                add(updateBody,body,10);
            }
            primary(updateBody,"下载更新",()->AppUpdater.startDownload(this));
            button(updateBody,"浏览器打开发布页",look.primary,look.card,10,0,()->openUpdateLink(url));
        }else if("ready".equals(s)){
            add(updateBody,label("SHA-256 与签名证书校验已通过，可直接覆盖升级。",14,look.primary,true),12);
            primary(updateBody,"立即安装",()->{
                String r=AppUpdater.install(this);
                if("permissionRequired".equals(r))toast("请先允许安装未知应用，返回后再次点击安装");
                else if("missing".equals(r))toast("安装包缺失或已变更，请重新下载");
                else if("error".equals(r))toast("无法打开系统安装器");
            });
            button(updateBody,"浏览器打开发布页",look.primary,look.card,10,0,()->openUpdateLink(url));
        }else if("signatureMismatch".equals(s)){
            String installed=String.valueOf(snap.get("installedCert"));
            String candidate=String.valueOf(snap.get("apkCert"));
            add(updateBody,label("签名证书与当前应用不一致，无法直接覆盖安装。\n\n当前签名："+installed+"\n新版签名："+candidate+"\n\n如需切换发行版，请先备份工作区数据。",13,look.error,false),12);
            button(updateBody,"浏览器打开发布页",look.primary,look.card,12,0,()->openUpdateLink(url));
        }else if("upToDate".equals(s)){
            add(updateBody,label("当前已是最新版本。",15,look.primary,true),12);
            button(updateBody,"重新检查",look.primary,look.card,12,0,()->AppUpdater.checkNow(this,null));
        }else if("error".equals(s)){
            add(updateBody,label(err.isEmpty()?"检查或下载更新失败。":err,14,look.error,false),12);
            primary(updateBody,"重试检查",()->AppUpdater.checkNow(this,null));
            button(updateBody,"浏览器打开发布页",look.primary,look.card,10,0,()->openUpdateLink(url));
        }else{
            add(updateBody,label("连接 GitHub 检查 Phanthy Pocket 官方发布。",14,look.text,false),12);
            primary(updateBody,"检查更新",()->AppUpdater.checkNow(this,null));
        }
    }
    private void updateBanner(LinearLayout root){
        java.util.Map<String,Object> snap=AppUpdater.currentSnapshot(this);
        String s=String.valueOf(snap.get("state"));
        if(!"available".equals(s)&&!"downloading".equals(s)&&!"verifying".equals(s)&&!"ready".equals(s)&&!"signatureMismatch".equals(s))return;
        boolean warn="signatureMismatch".equals(s);
        LinearLayout card=panel(root,warn?look.errorSurface:look.card,14);
        String title="ready".equals(s)?"新版本已下载待安装":
            "downloading".equals(s)?"正在下载新版本…":
            "verifying".equals(s)?"正在校验安装包…":
            warn?"发现新版本（签名不一致）":"发现新版本 "+snap.get("tag");
        LinearLayout row=box(true);
        horizontal(row,icon(warn?R.drawable.desk_error:R.drawable.desk_cloud,warn?look.error:look.primary),20,20,0);
        add(row,label(title,14,warn?look.error:look.primary,true),9);
        horizontal(row,pill("查看",warn?look.error:look.primary,look.surface),WRAP,WRAP,6);
        add(card,row,0);
        card.setClickable(true);card.setFocusable(true);
        card.setOnClickListener(v->showUpdateDialog(false));
    }
    private void dashboard(LinearLayout root){
        String status=Host.status;
        feedback(root,status,problem(status));
        updateBanner(root);
        LinearLayout card=panel(root,look.card,16);
        LinearLayout header=box(true);
        horizontal(header,icon(R.drawable.desk_folder,look.primary),22,22,0);
        add(header,label("本机工作区",18,look.ink,true),9);
        if(!narrow())horizontal(header,pill("Ubuntu · tawcroot",look.primary,look.surface),WRAP,WRAP,6);
        add(card,header,0);
        String directory=getSharedPreferences("presentation",MODE_PRIVATE).getString("dir","/root/workspace");
        TextView path=label(directory,13,look.cardText,false);
        path.setSingleLine(true);path.setTextDirection(View.TEXT_DIRECTION_LTR);
        path.setEllipsize(android.text.TextUtils.TruncateAt.MIDDLE);
        add(card,path,6);
        LinearLayout choices=box(false);
        program(choices,"codeo","Phanthy Code","图形界面");
        program(choices,"claude","Claude Code","移动对话");
        program(choices,"codex","Codex","移动对话");
        add(card,choices,16);
        boolean terminal=!"codeo".equals(selectedProgram);
        if(terminal)add(card,label("请先登录 PCL。首次使用需联网下载所选程序。",13,look.cardText,false),12);
        button(card,terminal?"选择项目并继续":"启动工作区",look.onPrimary,look.primary,14,R.drawable.desk_play,this::launchProgram);
        LinearLayout actions=panel(root,look.surface,16);pad(actions,0,0);
        boolean signed=status.contains("本地已登录")||status.contains("已完成登录")||status.contains("已获取模型目录");
        actionRow(actions,R.drawable.desk_account,signed?"重新登录 PCL":"PCL 登录","浏览器授权",()->startTask("login"));
        actionRow(actions,R.drawable.desk_check,"离线检查","环境与版本",()->startTask("status"));
        actionRow(actions,R.drawable.desk_cloud,"模型目录","联网检查",()->startTask("models"));
        actionRow(actions,R.drawable.desk_reload,"检查更新",updateBadgeText(AppUpdater.currentSnapshot(this)),()->showUpdateDialog(true));
    }
    private void sharedPanel(LinearLayout root){
        feedback(root,notice,notice!=null&&problem(notice));
        LinearLayout card=panel(root,look.card,16);
        add(card,label("连接 Phanthy Code",20,look.ink,true),0);
        add(card,label("在 DSH Go 或 Termux 的 Ubuntu 终端启动配套脚本，粘贴本次配对串。",14,look.cardText,false),8);
        EditText pair=entry(card,"粘贴 PCLO-… 配对串");
        Runnable connectPair=()->{
            if(waiting||Host.live!=null)return;
            try{
                String value=pair.getText().toString().trim();
                if(!value.startsWith("PCLO-"))throw new IllegalArgumentException();
                LocalPage target=LocalPage.parse(value);
                pair.setText("");connect(target);
            }catch(IllegalArgumentException invalid){
                pair.setError("请粘贴完整的本机配对串");pair.requestFocus();
            }
        };
        submitOnDone(pair,connectPair);
        button(card,"连接工作区",look.onPrimary,look.primary,14,R.drawable.desk_link,connectPair);
        LinearLayout actions=panel(root,look.surface,14);pad(actions,0,0);
        actionRow(actions,R.drawable.desk_local,"如何获取配对串","查看步骤",this::about);
        add(root,label("Claude Code 和 Codex 可在共享终端直接运行。\n配对串仅限本机使用，请勿发给他人。",13,look.text,false),14);
    }
    private void authorize(LinearLayout root,Host host){
        LinearLayout card=panel(root,look.surface,18);
        add(card,label("登录 Phanthy",21,look.ink,true),0);
        add(card,label("在系统浏览器中完成授权，再将完整结果粘贴到这里。",14,look.text,false),8);
        button(card,"打开官方授权页",look.primary,look.card,16,0,()->{
            String url=host.uri;
            if(url==null||Host.live!=host)return;
            try{startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE));}
            catch(ActivityNotFoundException missing){toast("没有找到系统浏览器");}
        });
        EditText field=entry(card,"粘贴浏览器返回的授权结果");
        Runnable send=()->{
            if(host.uri==null||Host.live!=host)return;
            String line=field.getText().toString().trim();
            if(line.isEmpty()||line.contains("\r")||line.contains("\n")){
                field.setError("请粘贴一行完整结果");field.requestFocus();return;
            }
            field.setText("");host.input(line);
        };
        submitOnDone(field,send);primary(card,"提交给 PCL",send);
    }
    private void running(LinearLayout root,LocalPage target){
        feedback(root,notice,notice!=null&&problem(notice));
        LinearLayout card=panel(root,look.card,18);
        add(card,label("Phanthy Code",21,look.ink,true),0);
        add(card,label(shared?"已连接共享环境":"本机服务运行中",14,look.primary,false),8);
        button(card,"返回工作区",look.onPrimary,look.primary,18,R.drawable.desk_play,()->openWorkspace(target));
        button(root,"备用网页界面",look.primary,look.surface,12,0,()->show(target));
        if(shared)button(root,"断开连接",look.text,look.surface,10,0,this::leave);
    }
    private void progress(LinearLayout root,Host host){
        String task=host==null?"":host.action;
        String title=waiting?"连接共享工作区":
            "status".equals(task)?"检查本机环境":"models".equals(task)?"检查模型目录":
            "login".equals(task)?"登录 Phanthy":"logout".equals(task)?"退出 PCL 登录":
            "codeo".equals(task)?"启动 Phanthy Code":"正在准备";
        LinearLayout card=panel(root,look.surface,18);
        add(card,label(title,20,look.ink,true),0);
        progressOwner=host;
        progressText=label(waiting?"正在核对本机服务…":Host.status,15,look.text,false);
        progressText.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        add(card,progressText,10);
        ProgressBar progress=new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
        progress.setIndeterminate(true);progress.setIndeterminateTintList(ColorStateList.valueOf(look.primary));
        add(card,progress,14);
    }
    private void home(){home(false);}
    private void home(boolean preserve){
        if(isFinishing()||isDestroyed())return;
        int offset=preserve&&desk!=null?desk.getScrollY():0;
        EditText previous=preserve&&secretOwner==Host.live?secret:null;
        boolean focused=previous!=null&&previous.hasFocus();
        if(previous==null)clearSecret();
        else{secret=null;secretOwner=null;}
        progressOwner=null;progressText=null;
        ScrollView scroll=new ScrollView(this);
        desk=scroll;
        scroll.setFillViewport(true);scroll.setBackgroundColor(look.paper);
        LinearLayout root=new LinearLayout(this){
            @Override protected void onMeasure(int width,int height){
                int w=Math.min(MeasureSpec.getSize(width),dp(584));
                super.onMeasure(MeasureSpec.makeMeasureSpec(w,MeasureSpec.EXACTLY),height);
            }
        };
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(16),dp(14),dp(16),dp(26));
        scroll.addView(root,new FrameLayout.LayoutParams(MATCH,WRAP,Gravity.CENTER_HORIZONTAL));
        Host h=Host.live;
        boolean idle=h==null&&!waiting&&!starting&&session==null;
        toolbar(root,idle);
        if(idle){
            modes(root);
            if(shared)sharedPanel(root);else dashboard(root);
        }else if(h!=null){
            if(h.uri!=null)authorize(root,h);
            else if(h.page!=null)running(root,h.page);
            else progress(root,h);
            button(root,"停止本机任务",look.error,look.errorSurface,16,0,()->confirmStop(h));
        }else if(shared&&session!=null)running(root,session);
        else progress(root,null);
        // Preserve the active editor in memory only and never across login tasks.
        if(previous!=null){
            if(secret!=null&&android.text.TextUtils.equals(previous.getHint(),secret.getHint())){
                int start=previous.getSelectionStart(),end=previous.getSelectionEnd();
                secret.setText(previous.getText());
                if(start>=0&&end>=0)secret.setSelection(start,end);
                if(focused)secret.requestFocus();
            }
            previous.setText("");
        }
        setContentView(scroll);
        if(offset>0)scroll.post(()->scroll.scrollTo(0,offset));
    }
    private void switchMode(boolean value){
        notice=null;shared=value;session=null;home();
    }
    private void startTask(String task){
        if(Host.live!=null||waiting||starting)return;
        notice=null;Host.status="正在启动…";starting=true;home();
        try{startForegroundService(new Intent(this,Host.class).setAction(task));}
        catch(RuntimeException denied){
            starting=false;Host.status="无法启动本机服务，请检查应用的后台运行权限。";home();
        }
    }
    private void confirmStop(Host h){
        prompt("停止当前任务？","正在进行的操作可能中断。","停止",(d,i)->{
            if(Host.live==h){notice=null;h.cancel();}
        });
    }
    private void connect(LocalPage target){
        int id=++sequence;waiting=true;notice=null;home();
        checks.execute(()->{
            boolean ok=false;
            try{ok=target.ready();}catch(Exception ignored){}
            boolean connected=ok;
            runOnUiThread(()->{
                if(id!=sequence||isFinishing()||isDestroyed())return;
                waiting=false;
                if(!connected){
                    notice="连接检查未通过。请确认终端已开始监听，再粘贴当前配对串。";
                    home();return;
                }
                if(Host.live!=null){notice=null;refresh();return;}
                session=target;notice=null;refresh();
            });
        });
    }
    private void openWorkspace(LocalPage page){
        if(page==null||web!=null)return;
        notice="";home();
        try{Space.open(this,page,shared,"/");}
        catch(RuntimeException failed){notice="无法打开工作区。可尝试备用网页界面。";home();}
    }
    @Override protected void onActivityResult(int request,int result,Intent data){
        super.onActivityResult(request,result,data);
        if(request!=703||isFinishing()||isDestroyed())return;
        Host host=Host.live;
        LocalPage page=shared?session:(host==null?null:host.page);
        // Returning from Flutter must not launch it again on a late service update.
        notice=page==null?null:"";
        if(!look.matches(this))updateAppearance();
        else home(true);
        if(result!=RESULT_OK||data==null)return;
        String command=data.getAction();
        if("web".equals(command)){
            if(page!=null)show(page);else toast("工作区已关闭");
        }else if("stop".equals(command)){
            if(host!=null)confirmStop(host);else if(shared)leave();
        }else if("login".equals(command)||"logout".equals(command)
                ||"models".equals(command)||"status".equals(command)){
            if(host!=null){toast("请先停止当前本机任务");return;}
            if(shared&&session!=null){toast("请先断开共享工作区");return;}
            shared=false;
            startTask(command);
        }
    }
    private LinearLayout webToolbar(){
        LinearLayout nav=box(true);
        nav.setBackgroundColor(look.paper);
        horizontal(nav,actionIcon(R.drawable.desk_back,"返回工作台",this::leave),48,48,0);
        TextView head=label("Phanthy Code",15,look.ink,true);
        head.setGravity(Gravity.CENTER);add(nav,head,0);
        horizontal(nav,actionIcon(R.drawable.desk_settings,"网页设置",()->WebPanel.settings(web)),48,48,0);
        horizontal(nav,actionIcon(R.drawable.desk_reload,"重新载入",()->{if(web!=null)web.reload();}),48,48,0);
        return nav;
    }
    private void show(LocalPage page){
        if(page==null||web!=null)return;
        desk=null;
        webFrame=box(false);
        webFrame.setBackgroundColor(look.paper);
        add(webFrame,webToolbar(),0);
        displaying=page;
        try{
            web=page.view(this,error->getWindow().getDecorView().post(()->{
                if(displaying==page){notice=error;closeWeb();home();}
            }));
            webFrame.addView(web,new LinearLayout.LayoutParams(MATCH,0,1));setContentView(webFrame);
        }catch(RuntimeException fail){
            notice="无法显示网页界面，请检查系统 WebView。";closeWeb();home();
        }
    }
    private void leave(){
        closeWeb();session=null;
        notice=shared?"已断开显示，服务仍由原终端控制。":"";
        home();
    }
    private void closeWeb(){
        displaying=null;webFrame=null;
        if(web!=null){
            WebView old=web;web=null;old.stopLoading();
            if(old.getParent() instanceof ViewGroup)((ViewGroup)old.getParent()).removeView(old);
            old.destroy();
        }
    }
    private void toast(String msg){Toast.makeText(this,msg,Toast.LENGTH_SHORT).show();}
    @Override public void onBackPressed(){
        if(web!=null){if(web.canGoBack())web.goBack();else leave();}
        else super.onBackPressed();
    }
    @Override protected void onDestroy(){
        if(Host.changed==observer)Host.changed=null;
        AppUpdater.removeListener(updateListener);
        if(menu!=null)menu.dismiss();
        if(dialog!=null)dialog.dismiss();
        ++sequence;checks.shutdownNow();clearSecret();closeWeb();super.onDestroy();
    }
}
