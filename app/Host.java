package io.github.kouzakiumi.pcldesk;

import android.app.*;
import android.content.Intent;
import android.os.*;
import java.lang.Process;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.*;
import java.util.regex.*;

/** The service owns only the lifetime of the official command, never its account. */
public final class Host extends Service {
    private static final String CHANNEL = "pcl_local";
    private static final Pattern AUTH = Pattern.compile(
        "^Open this URL to sign in: (https://code\\.phanthy\\.com/oauth/authorize\\?[^\\s]+)$");
    static volatile Host live;
    static volatile String status = "";
    static volatile Runnable changed;
    volatile LocalPage page;
    volatile String uri;
    volatile String action;
    private volatile Process child;
    private volatile boolean cancelled;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Runnable deadline = this::expire;
    private volatile boolean expired;
    private boolean serving() { return "codeo".equals(action); }
    private void update(String message) {
        status = message;
        ui.post(() -> { Runnable f = changed; if (f != null) f.run(); });
    }
    @Override public IBinder onBind(Intent intent) { return null; }
    @Override public int onStartCommand(Intent req, int flags, int id) {
        if (live != null) return START_NOT_STICKY;
        action = req == null ? null : req.getAction();
        if (!("models".equals(action) || serving() || "status".equals(action) || "login".equals(action) || "logout".equals(action))) {
            stopSelf(); return START_NOT_STICKY;
        }
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "本机终端", NotificationManager.IMPORTANCE_LOW));
        PendingIntent open = PendingIntent.getActivity(this, 0, new Intent(this, Desk.class),
            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        startForeground(42, new Notification.Builder(this, CHANNEL).setOngoing(true).setSmallIcon(R.drawable.running)
            .setContentTitle("Phanthy Pocket").setContentText("本机任务运行中，点按查看或停止").setContentIntent(open).build());
        live = this;
        update("正在准备独立 Linux 环境…");
        worker.execute(this::run);
        return START_NOT_STICKY;
    }
    private void expire(){
        if (live != this || page != null || uri != null || cancelled) return;
        expired=true;
        update("等待官方服务就绪超时，正在结束本次启动。");
        new Thread(this::closeInput,"pcl-timeout").start();
    }
    private String source(String name) throws IOException {
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                getAssets().open(name), StandardCharsets.UTF_8))) {
            StringBuilder js = new StringBuilder();
            for (String l; (l=reader.readLine())!=null; ) js.append(l).append('\n');
            return js.toString();
        }
    }
    private void run() {
        String result = "任务已结束。";
        LaunchReport report = new LaunchReport(action);
        try {
            Guest.install(this, this::update);
            if (cancelled) return;
            LocalPage target = serving() ? LocalPage.fresh() : null;
            if ("status".equals(action)) {
                update("正在检查 Bun 和 Phanthy Code 版本…");
                Process probe = Guest.command(this,"/opt/node/bin/node","-e",source("check.cjs"))
                        .redirectErrorStream(true).start();
                try (BufferedReader lines=new BufferedReader(new InputStreamReader(
                        probe.getInputStream(), StandardCharsets.UTF_8))){
                    for(String line; (line=lines.readLine())!=null;) {
                        if(line.startsWith("CHECK ")) report.observe(line);
                    }
                }
                probe.waitFor();
                if(cancelled) return;
            }
            String script=source("supervisor.cjs");
            update(target != null ? "正在由官方 PCL 启动本机服务…" :
                    "models".equals(action) ? "正在通过 PCL 获取模型目录…" :
                    "status".equals(action) ? "正在离线检查 PCL 和本机程序…" : "正在运行官方 PCL…");
            Process p = Guest.command(this, "/opt/node/bin/node", "-e", script, action,
                    target == null ? "0" : String.valueOf(target.port)).redirectErrorStream(true).start();
            child = p;
            if (target != null) ui.postDelayed(deadline,120000);
            if (cancelled) closeInput(); else send(target == null ? "" : target.password);
            boolean logged = false, checked = false, nativeFound = false;
            try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream(), StandardCharsets.UTF_8))) {
                for (String line; (line = r.readLine()) != null;) {
                    if (cancelled) continue;
                    // Do not store raw CLI lines or forward arbitrary links to the browser.
                    if (page == null) {
                        boolean fetching = report.catalog;
                        report.observe(line);
                        if (!fetching && report.catalog) update("PCL 正在获取模型目录…");
                    }
                    Matcher url = AUTH.matcher(line);
                    if (url.matches() && ("login".equals(action) || "models".equals(action) || serving())) {
                        uri = url.group(1);
                        ui.removeCallbacks(deadline);
                        update("PCL 正在等待浏览器授权。");
                    }
                    if ("status".equals(action)) {
                        if (line.contains("登录状态: ")) { checked = true; logged = line.contains("已登录"); }
                        if (line.contains("phanthy-codeo: /opt/pcl/codeo/node_modules/.bin/phanthy-codeo")) nativeFound = true;
                    }
                    if (target != null && line.endsWith("Phanthy Code" + " server listening on http://127.0.0.1:" + target.port)) {
                        report.stage="本机服务连接";
                        update("官方程序已开始监听，正在检查本机连接…");
                        int tries = 0;
                        while (!target.ready()) {
                            if (cancelled || !p.isAlive() || ++tries >= 15) throw new IOException("health");
                            Thread.sleep(350);
                        }
                        if (cancelled) break;
                        ui.removeCallbacks(deadline);
                        page = target;
                        update("服务已就绪，返回后可重新打开。");
                    }
                }
            }
            int code = p.waitFor();
            if (code != 0) result = report.exit(code);
            else if ("models".equals(action)) {
                result=report.count==null ? "PCL 已结束，未确认模型目录是否更新。"
                        : "PCL 已获取模型目录，共 "+report.count+" 个模型。";
            }
            else if ("status".equals(action)) {
                result = checked && nativeFound ? "PCL 已识别 Phanthy Code · " + (logged ? "本地已登录" : "尚未登录")
                     : "检查未通过，PCL 未报告完整的本地状态。";
                result += "\n" + (report.versions.length()==0?"未收到程序版本信息":report.versions.toString());
            } else if ("login".equals(action)) result = "PCL 已完成登录。";
            else if ("logout".equals(action)) result = "PCL 已退出登录。";
            else result = "本机服务已退出。";
        } catch (Guest.EnvironmentIssue e) {
            result = e.getMessage();
        } catch (Exception e) {
            result = child == null ? "无法准备独立运行环境。请检查 ARM64 支持和可用空间。"
                    : "未通过本机连接检查，已停止启动。";
            if (child != null && e instanceof IOException && e.getMessage()!=null && e.getMessage().matches("本机[一-龥，。 、0-9A-Z]+")) result=e.getMessage();
        } finally {
            ui.removeCallbacks(deadline);
            closeInput();
            Process p = child;
            if (p != null && p.isAlive()) {
                try { p.waitFor(); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
            }
            String end = cancelled ? "已停止本机任务。" : expired ? report.stage+"等待超时，已停止。" : result;
            ui.post(() -> {
                page = null; child = null; uri = null;
                if (live == this) live = null;
                stopForeground(true);
                stopSelf();
                getSharedPreferences("local", MODE_PRIVATE).edit().putString("last",end).apply();
                update(end);
            });
        }
    }
    private synchronized void send(String data) throws IOException {
        OutputStream pipe = child.getOutputStream();
        pipe.write((data + "\n").getBytes(StandardCharsets.UTF_8));
        pipe.flush();
    }
    void input(String line) {
        if (uri == null || cancelled || child == null) return;
        uri = null;
        if (serving()) ui.postDelayed(deadline,120000);
        update("已交给官方 PCL，等待结果…");
        new Thread(() -> {
            try { send(line); } catch (Exception e) { cancel(); }
        }, "pcl-input").start();
    }
    private synchronized void closeInput() {
        try { if (child != null) child.getOutputStream().close(); } catch (IOException ignored) {}
    }
    void cancel() {
        cancelled = true;
        uri = null;
        page = null;
        update("正在停止本机任务…");
        new Thread(this::closeInput, "pcl-stop").start();
    }
    @Override public void onDestroy() {
        if (live == this) { live = null; cancel(); }
        worker.shutdown();
        super.onDestroy();
    }
}

