package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

/** Activity-owned stdio or PTY. Only the installed PCL launches the selected agent. */
final class CliBridge implements AutoCloseable {
    private static final String NODE = "/opt/node/bin/node";
    private static final File DISCARD = new File("/dev/null");
    private final Context app;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final MethodChannel channel;
    private final ExecutorService tasks = Executors.newCachedThreadPool();
    private final ExecutorService writer = Executors.newSingleThreadExecutor();
    private volatile boolean closed;
    private final String selected;
    private Session listing;
    // Only the UI thread changes ownership. Events from a previous process must
    // never reach the next terminal, even if the first exits during startup.
    private Session current;

    private static final class Session {
        final String agent;
        final boolean install;
        boolean conversation;
        Object foreground;
        final MethodChannel.Result launch;
        final List<MethodChannel.Result> stops = new ArrayList<>();
        final Semaphore outputSlots = new Semaphore(32);
        final Semaphore inputBytes = new Semaphore(1024 * 1024);
        volatile Process child;
        volatile boolean stopping, timedOut;
        boolean started;
        Session(String agent, boolean install, MethodChannel.Result result) {
            this.agent = agent;
            this.install = install;
            this.launch = result;
        }
    }

    CliBridge(Activity owner, FlutterEngine engine) {
        app = owner.getApplicationContext();
        selected = "/claude".equals(owner.getIntent().getStringExtra("tab")) ? "claude" : "codex";
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "pocket/pty");
        channel.setMethodCallHandler(this::handle);
    }

    private boolean installed(String agent) {
        File bin = new File(app.getFilesDir(), "runtime/home/.local/share/pocket-cli/"
                + agent + "/bin/" + agent);
        return bin.isFile() && bin.canExecute();
    }

    private static String encode(String data) {
        return Base64.getEncoder().encodeToString(data.getBytes(StandardCharsets.UTF_8));
    }

    private static String size(MethodCall call) {
        Object x = call.argument("cols"), y = call.argument("rows");
        if (!(x instanceof Integer cols) || !(y instanceof Integer rows)
                || cols < 1 || cols > 1000 || rows < 1 || rows > 1000) return null;
        return cols + " " + rows;
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        if (closed) { result.error("closed", "终端已关闭。", null); return; }
        Session s = current;
        if ("stop".equals(call.method)) {
            if (s == null) { result.success(true); return; }
            s.stops.add(result);
            stop(s);
            return;
        }
        if (!(call.arguments instanceof Map)) {
            result.error("input", "缺少调用参数。", null); return;
        }
        if ("write".equals(call.method) || "resize".equals(call.method)) {
            if (s == null || !s.started || s.stopping) { result.success(false); return; }
            if ("resize".equals(call.method)) {
                if (s.conversation) { result.success(false); return; }
                String dims = size(call);
                if (dims == null) { result.success(false); return; }
                send(s, "R " + dims, result);
            } else {
                Object data = call.argument("data");
                if (!(data instanceof String text) || text.length() > 262144) {
                    result.success(false); return;
                }
                if (text.isEmpty()) { result.success(true); return; }
                send(s, "W " + encode(text), result);
            }
            return;
        }
        if (!"inspect".equals(call.method) && !"install".equals(call.method)
                && !"start".equals(call.method) && !"folders".equals(call.method)) {
            result.notImplemented(); return;
        }
        Object name = call.argument("agent");
        if (name == null && "folders".equals(call.method)) name = selected;
        if (!selected.equals(name)) {
            result.error("agent", "只支持 Claude Code 和 Codex。", null); return;
        }
        String agent = (String) name;
        if ("folders".equals(call.method)) {
            Object dir = call.argument("directory");
            if (!(dir instanceof String path) || !validPath(path)) {
                result.error("input", "请使用 Linux 绝对路径。", null); return;
            }
            if (listing != null) stop(listing);
            Session browse = new Session(agent, true, result);
            listing = browse;
            tasks.execute(() -> folders(browse, path));
            return;
        }
        if ("inspect".equals(call.method)) {
            tasks.execute(() -> {
                boolean present = installed(agent);
                ui.post(() -> { if (!closed) result.success(present); });
            });
            return;
        }
        if (s != null) { result.error("busy", "请先结束当前任务。", null); return; }
        boolean install = "install".equals(call.method);
        String init;
        if (install) {
            init = null;
        } else {
            Object dir = call.argument("directory");
            String dims = size(call);
            if (dims == null || !(dir instanceof String path) || !validPath(path)) {
                result.error("input", "请检查 Linux 工作目录与终端尺寸。", null); return;
            }
            boolean history = Boolean.TRUE.equals(call.argument("history"));
            if(history && (!"claude".equals(agent)||Boolean.TRUE.equals(call.argument("conversation")))){
                result.error("input","无法使用此历史入口。",null);return;
            }
            init = (history ? "H " : "I ") + dims + " " + encode(path);
        }
        Session job = new Session(agent, install, result);
        job.conversation = "start".equals(call.method) && Boolean.TRUE.equals(call.argument("conversation"));
        if (!install) job.foreground=CliForeground.acquire(app);
        current = job;
        tasks.execute(() -> run(job, init));
    }

    private static boolean validPath(String path) {
        return path.length() <= 4096 && path.startsWith("/") && !path.matches("(?s).*[\\x00-\\x1f\\x7f].*");
    }

    // Resolve only in the guest namespace. Do not follow directory symlinks or
    // descend into Android's bind mounts. No shell, PCL, login, or network.
    private static final String FOLDERS = """
        const fs = require('node:fs')
        const path = require('node:path').posix
        const hidden = new Set(['/dev','/proc','/sys','/system','/apex','/root/.l2s'])
        try {
          const arg = Buffer.from(fs.readFileSync(0, 'ascii').trim(), 'base64').toString('utf8')
          if (!arg.startsWith('/')) process.exit(2)
          const dir = path.resolve(arg)
          let current = '/'
          for (const part of dir.split('/').filter(Boolean)) {
            current = path.join(current, part)
            if (hidden.has(current) || !fs.lstatSync(current).isDirectory()) process.exit(2)
          }
          for (const item of fs.readdirSync(dir, {withFileTypes:true})) {
            if (!item.isDirectory() || /[\\x00-\\x1f\\x7f]/.test(item.name)) continue
            const child = path.join(dir, item.name)
            if (!hidden.has(child)) process.stdout.write(Buffer.from(child).toString('base64') + '\\n')
          }
        } catch { process.exitCode = 1 }
        """;

    private void folders(Session browse, String path) {
        List<String> children = new ArrayList<>();
        boolean ok = false;
        Runnable deadline = () -> {
            if (!closed && listing == browse) stop(browse);
        };
        try {
            Guest.install(app, ignored -> {
                if (closed || browse.stopping) throw new CancellationException();
            });
            if (closed || browse.stopping) return;
            Process p = Guest.command(app, NODE, "-e", FOLDERS).redirectError(DISCARD).start();
            browse.child = p;
            if (closed || browse.stopping) return;
            ui.postDelayed(deadline, 30000);
            frame(p, encode(path));
            p.getOutputStream().close();
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                    p.getInputStream(), StandardCharsets.US_ASCII))) {
                for (String line; (line = reader.readLine()) != null;) {
                    if (closed || browse.stopping) return;
                    String child = new String(Base64.getDecoder().decode(line), StandardCharsets.UTF_8);
                    if (validPath(child)) children.add(child);
                }
            }
            ok = p.waitFor() == 0;
        } catch (Exception ignored) {
            // Error details may include user paths. Do not forward them.
        } finally {
            ui.removeCallbacks(deadline);
            if (browse.child != null) terminate(browse.child, true);
            boolean success = ok;
            ui.post(() -> {
                if (closed) return;
                if (listing == browse) listing = null;
                if (success && !browse.stopping) browse.launch.success(children);
                else browse.launch.error("directory", "无法读取 Linux 目录。", null);
            });
        }
    }

    private String script(String asset) throws IOException {
        try (BufferedReader r = new BufferedReader(new InputStreamReader(
                app.getAssets().open(asset), StandardCharsets.UTF_8))) {
            StringBuilder js = new StringBuilder();
            for (String line; (line = r.readLine()) != null;) js.append(line).append('\n');
            return js.toString();
        }
    }

    private static void frame(Process child, String line) throws IOException {
        OutputStream out = child.getOutputStream();
        out.write((line + "\n").getBytes(StandardCharsets.US_ASCII));
        out.flush();
    }

    private void send(Session s, String line, MethodChannel.Result result) {
        int weight = Math.max(256, line.length());
        if (!s.inputBytes.tryAcquire(weight)) { result.success(false); return; }
        writer.execute(() -> {
            boolean ok = false;
            try {
                if (!s.stopping && s.child != null) {
                    frame(s.child, line);
                    ok = true;
                }
            } catch (IOException ignored) {
                // The terminal may have exited between queueing and this write.
            } finally {
                s.inputBytes.release(weight);
                boolean delivered = ok;
                ui.post(() -> { if (!closed) result.success(delivered); });
            }
        });
    }

    private void output(Session s, String text) throws InterruptedException {
        s.outputSlots.acquire();
        ui.post(() -> {
            try {
                if (!closed && current == s && s.started && !s.stopping)
                    channel.invokeMethod("data", text);
            } finally {
                s.outputSlots.release();
            }
        });
    }

    private void run(Session s, String init) {
        int code = 1;
        String failure = "setup";
        Runnable timeout = () -> {
            if (current == s && !s.started && !s.stopping && !closed) {
                s.timedOut = true;
                stop(s);
            }
        };
        try {
            Guest.install(app, ignored -> {
                if (closed || s.stopping) throw new CancellationException();
            });
            if (s.stopping || closed) return;
            if (!s.install && !installed(s.agent)) { failure = "missing"; return; }
            failure = s.install ? "install" : "pty";
            ProcessBuilder pb = Guest.command(app, NODE, "-e",
                    script(s.install ? "install.cjs" : s.conversation ? "conversation.cjs" : "pty.cjs"), s.agent);
            if (s.conversation && !s.install) pb.command().add(BuildConfig.VERSION_NAME);
            pb.redirectError(DISCARD);
            if (s.install) pb.redirectOutput(DISCARD);
            if (s.stopping || closed) return;
            Process p = pb.start();
            s.child = p;
            if (s.stopping || closed) return;
            if (s.install) {
                p.getOutputStream().close();
                if (!p.waitFor(15, TimeUnit.MINUTES)) { failure = "timeout"; return; }
                if (p.exitValue() == 0 && installed(s.agent)) code = 0;
                return;
            }
            ui.postDelayed(timeout, 60000);
            frame(p, init);
            boolean ready = false;
            try (BufferedReader input = new BufferedReader(new InputStreamReader(
                    p.getInputStream(), StandardCharsets.US_ASCII))) {
                for (String line; (line = input.readLine()) != null;) {
                    if (s.stopping || closed) break;
                    if (!ready && line.equals("READY")) {
                        ready = true;
                        ui.removeCallbacks(timeout);
                        ui.post(() -> {
                            if (!closed && current == s && !s.stopping) {
                                s.started = true;
                                s.launch.success(true);
                                if(s.conversation && s.foreground==null)
                                    channel.invokeMethod("data","{\"type\":\"selectionNotice\",\"message\":\"无法开启前台服务，切到后台后可能暂停。\"}");
                            }
                        });
                    } else if (ready && line.startsWith("D ") && line.length() <= 1048578) {
                        output(s, new String(Base64.getDecoder().decode(line.substring(2)), StandardCharsets.UTF_8));
                    } else if (ready && line.matches("X [0-9]{1,3}")) {
                        code = Integer.parseInt(line.substring(2));
                        break;
                    } else if (!ready && line.matches("F (agent|login|status|directory|input|missing|pty)")) {
                        failure = line.substring(2);
                        break;
                    } else {
                        break;
                    }
                }
            }
        } catch (Exception ignored) {
            // Neither CLI output nor exceptions containing user paths reach logs or Flutter.
        } finally {
            ui.removeCallbacks(timeout);
            if (s.child != null) terminate(s.child, s.install);
            int exit = code;
            String reason = failure;
            ui.post(() -> complete(s, exit, reason));
        }
    }

    private void complete(Session s, int code, String failure) {
        CliForeground.release(s.foreground);
        if (current != s) return;
        current = null;
        if (closed) return;
        if (s.started) channel.invokeMethod("exit", s.stopping ? 130 : code);
        else if (s.install && !s.stopping && code == 0) s.launch.success(true);
        else {
            String reason = s.timedOut ? "timeout" : s.stopping ? "cancelled" : failure;
            String message = switch (reason) {
                case "login" -> "请先回到工作台登录 PCL。";
                case "missing" -> "请先安装所选终端程序。";
                case "directory" -> "Linux 工作目录不存在或无法访问。";
                case "install" -> "安装未完成，请检查网络和剩余空间。";
                case "timeout" -> "等待本机程序超时。";
                case "setup" -> "无法准备 Linux 环境。";
                case "cancelled" -> "本机任务已取消。";
                case "status" -> "无法检查 PCL 登录状态。";
                default -> "无法启动本机终端。";
            };
            s.launch.error(reason, message, null);
        }
        for (MethodChannel.Result stop : s.stops) stop.success(s.child == null || !s.child.isAlive());
    }

    private static void terminate(Process p, boolean install) {
        try {
            if (install && p.isAlive()) p.destroy();
            try { p.getOutputStream().close(); } catch (IOException ignored) {}
            if (!p.waitFor(4, TimeUnit.SECONDS)) {
                p.destroy();
                if (!p.waitFor(2, TimeUnit.SECONDS)) {
                    p.destroyForcibly();
                    p.waitFor(2, TimeUnit.SECONDS);
                }
            }
        } catch (InterruptedException interrupted) {
            p.destroyForcibly();
            Thread.currentThread().interrupt();
        } finally {
            try { p.getInputStream().close(); } catch (IOException ignored) {}
            try { p.getErrorStream().close(); } catch (IOException ignored) {}
        }
    }

    private void stop(Session s) {
        if (s.stopping) return;
        s.stopping = true;
        Process p = s.child;
        if (p != null) tasks.execute(() -> terminate(p, s.install));
    }

    @Override public void close() {
        if (closed) return;
        closed = true;
        channel.setMethodCallHandler(null);
        if (current != null) stop(current);
        if (listing != null) stop(listing);
        writer.shutdownNow();
        tasks.shutdown();
    }
}
