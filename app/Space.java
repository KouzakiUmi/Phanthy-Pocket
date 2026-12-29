package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.os.Bundle;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/** Only an internal Activity can attach to a live local service. The endpoint
 * and Basic secret never enter intents, saved state, logs or preferences. */
public final class Space extends FlutterActivity {
    private static final String CHANNEL = "pocket/frontend";
    private static LocalPage pending;
    private LocalPage page;
    private boolean shared;
    private boolean background;
    private MethodChannel channel;
    private CliBridge terminal;
    private WebPanel browser;
    private final ExecutorService checks=Executors.newSingleThreadExecutor();
    private final AppUpdater.Listener updateListener = snapshot -> runOnUiThread(() -> {
        MethodChannel active = channel;
        if (active != null && !isFinishing() && !isDestroyed()) {
            active.invokeMethod("updateState", snapshot);
        }
    });
    private static final Set<String> operations=new HashSet<>(Arrays.asList("login","logout","models","status","stop","web","home"));
    private static final Set<String> preferences=new HashSet<>(Arrays.asList("ui","mono","theme","palette","haptics","reduceMotion","autoCheckUpdate","size","codeSize","compact","dir","remoteDir","showReasoning","enter","codeWrap","modelOrder","chatDefaults","modelSelections","pinnedSessions",TaskNotices.PREFERENCE));
    static void open(Activity source,LocalPage target,boolean shared,String tab) {
        pending=target;
        Intent go=new Intent(source,Space.class);
        go.putExtra("shared",shared).putExtra("tab",tab);
        source.startActivityForResult(go,703);
    }
    @Override protected void onCreate(Bundle state) {
        setTheme(PocketAppearance.isDark(this)?R.style.PocketDark:R.style.Pocket);
        shared=getIntent().getBooleanExtra("shared",false);
        page=pending;
        pending=null;
        if (!shared && page==null && "/".equals(getIntent().getStringExtra("tab")) && Host.live!=null) page=Host.live.page;
        super.onCreate(state);
        PocketAppearance.applyBars(this);
    }
    @Override protected void onStart() {
        background=false;
        super.onStart();
        TaskNotices.clear(this);
    }
    @Override protected void onStop() {
        background=true;
        super.onStop();
    }
    @Override protected void onResume() {
        super.onResume();
        PocketAppearance.applyBars(this);
    }
    @Override public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        PocketAppearance.applyBars(this);
        if(browser!=null)browser.refreshAppearance();
    }
    private SharedPreferences prefs() {
        return getSharedPreferences("presentation",MODE_PRIVATE);
    }
    @Override public void configureFlutterEngine(FlutterEngine engine){
        super.configureFlutterEngine(engine);
        String tab=getIntent().getStringExtra("tab");
        if(!shared && ("/claude".equals(tab)||"/codex".equals(tab))) terminal=new CliBridge(this,engine);
        channel=new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),CHANNEL);
        AppUpdater.addListener(updateListener);
        channel.setMethodCallHandler((call,result)->{
            switch(call.method){
                case "init": {
                    Map<String,Object> data=new HashMap<>();
                    data.put("version",BuildConfig.VERSION_NAME);
                    data.put("versionCode",BuildConfig.VERSION_CODE);
                    data.put("update",AppUpdater.currentSnapshot(this));
                    data.put("tab",getIntent().getStringExtra("tab"));
                    data.put("prefs",prefs().getAll());
                    data.put("shared",shared);
                    data.put("active",Host.live!=null);
                    if(page!=null){
                        data.put("codeo",page.codeo);
                        data.put("port",page.port);
                        data.put("password",page.password);
                    }
                    result.success(data);break;
                }
                case "updateState": {
                    result.success(AppUpdater.currentSnapshot(this));
                    break;
                }
                case "checkUpdate": {
                    AppUpdater.checkNow(this, snap -> runOnUiThread(() -> {
                        if (!isDestroyed()) result.success(snap);
                    }));
                    break;
                }
                case "downloadUpdate": {
                    AppUpdater.startDownload(this);
                    result.success(AppUpdater.currentSnapshot(this));
                    break;
                }
                case "cancelUpdate": {
                    AppUpdater.cancelDownload();
                    result.success(AppUpdater.currentSnapshot(this));
                    break;
                }
                case "installUpdate": {
                    String status = AppUpdater.install(this);
                    Map<String,Object> out = new HashMap<>();
                    out.put("status", status);
                    out.put("snapshot", AppUpdater.currentSnapshot(this));
                    result.success(out);
                    break;
                }
                case "save": {
                    String name=call.argument("key"),value=call.argument("value");
                    int max=("modelSelections".equals(name)||"chatDefaults".equals(name)||"pinnedSessions".equals(name))?65536:4096;
                    if(!preferences.contains(name)||value==null||value.length()>max) {result.error("input","设置无效",null);break;}
                    if(TaskNotices.PREFERENCE.equals(name)){
                        if("true".equals(value)){
                            if(!TaskNotices.enable(this)){
                                result.error("notice","系统暂时无法创建任务提醒渠道。",null);break;
                            }
                        }else if("false".equals(value)) TaskNotices.clear(this);
                        else {result.error("input","设置无效",null);break;}
                    }
                    prefs().edit().putString(name,value).apply();
                    if("theme".equals(name)||"palette".equals(name))PocketAppearance.applyBars(this);
                    result.success(null);break;
                }
                case "taskNotice": {
                    TaskNotice event=TaskNotice.forBackground(call.arguments,
                        background && !isFinishing() && !isDestroyed(),
                        prefs().getString(TaskNotices.PREFERENCE,"false"));
                    result.success(TaskNotices.post(this,event));
                    break;
                }
                case "clearTaskNotices":
                    TaskNotices.clear(this);
                    result.success(null);
                    break;
                case "noticeStatus":
                    result.success(TaskNotices.permitted(this));
                    break;
                case "noticeSettings":
                    if(TaskNotices.settings(this))result.success(null);
                    else result.error("notice","请在系统设置中打开 Phanthy Pocket 的通知管理。",null);
                    break;
                case "openLink": {
                    String url=call.argument("url");
                    try {
                        android.net.Uri uri=url==null?null:android.net.Uri.parse(url);
                        if(uri==null||url.length()>16384||!uri.isHierarchical()
                                ||!("https".equalsIgnoreCase(uri.getScheme())||"http".equalsIgnoreCase(uri.getScheme()))
                                ||uri.getHost()==null||uri.getHost().isEmpty()||uri.getUserInfo()!=null
                                ||url.indexOf('\\')>=0||url.chars().anyMatch(c->c<=32||c==127)) {
                            result.error("link","仅可打开有效的网页链接。",null);break;
                        }
                        // A fresh external intent never inherits the WebView's Basic credentials.
                        startActivity(new Intent(Intent.ACTION_VIEW,uri.normalizeScheme())
                                .addCategory(Intent.CATEGORY_BROWSABLE));
                        result.success(null);
                    } catch(RuntimeException unavailable) {
                        result.error("link","没有可用的浏览器，请复制链接。",null);
                    }
                    break;
                }
                case "account":
                case "status": {
                    if(shared){result.error("shared","共享模式由宿主终端管理账号。",null);break;}
                    boolean details=call.method.equals("account");
                    checks.execute(()->readAccount(details,result));
                    break;
                }
                case "exit":{
                    String op=call.argument("action");
                    if (!operations.contains(op)||(shared&&!op.equals("web")&&!op.equals("home"))){
                        result.error("action","当前操作不可用。",null);break;
                    }
                    if(op.equals("web")){
                        openWeb(call.argument("directory"),call.argument("sessionID"),call.argument("selection"),result);
                        break;
                    }
                    if(!op.equals("home"))setResult(RESULT_OK,new Intent().setAction(op));
                    result.success(null);
                    finish();break;
                }
                default:result.notImplemented();
            }
        });
    }
    // Keep the current Flutter engine, navigation stack and pairing alive.
    // Completing on dismissal lets Dart refresh the same conversation once.
    private void openWeb(String directory,String sessionID,Object selection,MethodChannel.Result result){
        if(page==null || browser!=null || isFinishing() || isDestroyed()){
            result.error("web","当前工作区无法打开网页。",null);
            return;
        }
        try{
            WebPanel panel=new WebPanel(this,page,directory,sessionID,selection);
            browser=panel;
            panel.setOnDismissListener(ignored->{
                if(browser!=panel)return;
                browser=null;
                if(panel.failure()==null)result.success(panel.choiceResult());
                else result.error("web",panel.failure(),null);
            });
            panel.show();
        }catch(RuntimeException unavailable){
            closeWeb();
            result.error("web","无法打开网页，请检查系统 WebView。",null);
        }
    }
    private void closeWeb(){
        WebPanel panel=browser;
        browser=null;
        if(panel!=null){
            panel.setOnDismissListener(null);
            panel.closeImmediately();
        }
    }
    private void readAccount(boolean details, MethodChannel.Result result) {
        try {
            List<String> lines=new ArrayList<>();
            if(!Guest.ready(this)){
                runOnUiThread(()->result.success(Collections.singletonList("未准备独立环境")));return;
            }
            Process child=Guest.command(this,"/opt/pcl/node_modules/.bin/pcl",details?"account":"status")
                .redirectErrorStream(true).start();
            child.getOutputStream().close();
            try(BufferedReader input=new BufferedReader(new InputStreamReader(child.getInputStream(), StandardCharsets.UTF_8))){
                for(String l;(l=input.readLine())!=null;){
                    String line=l.trim();
                    if(!details){
                        if(line.startsWith("登录状态: "))lines.add(line.contains("已登录")?"已登录":"未登录");
                    }else if(line.matches("^(账号|组织|可用总积分|钱包可用积分|积分来源|冻结/预留积分|套餐|当前环境|当前套餐|云桌面|非云|当前.*窗口|本地环境).*")
                              && !line.contains("http") && !line.toLowerCase(Locale.ROOT).matches(".*(token|bearer|password|api.key|secret).*")){
                        lines.add(line);
                    }
                }
            }
            int code=child.waitFor();
            if(code!=0||lines.isEmpty())throw new java.io.IOException();
            runOnUiThread(()->{if(!isDestroyed())result.success(lines);});
        }catch(Exception e){
            runOnUiThread(()->{if(!isDestroyed())result.error("pcl","PCL 没有返回可用的账号信息，请核对登录和网络。",null);});
        }
    }
    @Override public void cleanUpFlutterEngine(FlutterEngine engine){
        AppUpdater.removeListener(updateListener);
        closeWeb();
        if(terminal!=null){terminal.close();terminal=null;}
        if(channel!=null)channel.setMethodCallHandler(null);
        channel=null;
        super.cleanUpFlutterEngine(engine);
    }
    @Override protected void onDestroy(){AppUpdater.removeListener(updateListener);checks.shutdown();page=null;super.onDestroy();}
}
