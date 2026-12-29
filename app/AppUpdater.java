package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningInfo;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/** Thread-safe in-app release checker, verifier, downloader, and installer. */
public final class AppUpdater {
    public interface Listener {
        void onUpdateState(Map<String, Object> snapshot);
    }

    public interface Callback {
        void onDone(Map<String, Object> snapshot);
    }

    private static final String META_PREFS = "update_meta";
    private static final String UI_PREFS = "presentation";
    private static final long AUTO_CHECK_INTERVAL_MS = 24L * 60 * 60 * 1000;
    private static final int MAX_REDIRECTS = 5;

    private static final Object LOCK = new Object();
    private static final ExecutorService CHECK_EXEC = Executors.newSingleThreadExecutor();
    private static final ExecutorService DOWNLOAD_EXEC = Executors.newSingleThreadExecutor();
    private static final CopyOnWriteArrayList<Listener> LISTENERS = new CopyOnWriteArrayList<>();
    private static final AtomicBoolean CANCELLED = new AtomicBoolean(false);
    private static volatile HttpURLConnection activeDownload;

    private static boolean loaded;
    private static String state = "idle";
    private static UpdateCheck.ReleaseInfo release;
    private static String error = "";
    private static long downloadedBytes;
    private static long totalBytes;
    private static long checkedAt;
    private static String installedCert = "";
    private static String apkCert = "";
    private static String cachedVersion = "";
    private static String cachedTag = "";
    private static String cachedReleaseUrl = UpdateCheck.RELEASES_PAGE;
    private static boolean checking;
    private static boolean downloading;

    private AppUpdater() {}

    public static void addListener(Listener listener) {
        if (listener != null) LISTENERS.addIfAbsent(listener);
    }

    public static void removeListener(Listener listener) {
        LISTENERS.remove(listener);
    }

    private static void ensureLoaded(Context ctx) {
        synchronized (LOCK) {
            if (loaded) return;
            loaded = true;
            SharedPreferences sp = ctx.getApplicationContext().getSharedPreferences(META_PREFS, Context.MODE_PRIVATE);
            checkedAt = sp.getLong("checkedAt", 0L);
            cachedVersion = sp.getString("latestVersion", "");
            cachedTag = sp.getString("latestTag", "");
            cachedReleaseUrl = sp.getString("releaseUrl", UpdateCheck.RELEASES_PAGE);
        }
    }

    private static File updatesDir(Context ctx) {
        return new File(ctx.getApplicationContext().getCacheDir(), "updates");
    }

    private static File apkFile(Context ctx) {
        return new File(updatesDir(ctx), "latest.apk");
    }

    private static File partFile(Context ctx) {
        return new File(updatesDir(ctx), "latest.apk.part");
    }

    private static boolean canInstall(Context ctx) {
        try {
            return ctx.getPackageManager().canRequestPackageInstalls();
        } catch (RuntimeException ignored) {
            return false;
        }
    }

    public static Map<String, Object> currentSnapshot(Context ctx) {
        ensureLoaded(ctx);
        boolean installAllowed = canInstall(ctx);
        synchronized (LOCK) {
            Map<String, Object> out = new HashMap<>();
            out.put("state", state);
            out.put("currentVersion", BuildConfig.VERSION_NAME);
            out.put("currentCode", BuildConfig.VERSION_CODE);
            if (release != null) {
                out.put("version", release.version);
                out.put("tag", release.tag);
                out.put("apkName", release.apkName);
                out.put("apkSize", release.apkSize);
                out.put("sha256", release.sha256 == null ? "" : release.sha256);
                out.put("publishedAt", release.publishedAt);
                out.put("notes", release.notes);
                out.put("releaseUrl", release.htmlUrl);
                out.put("hasUpdate", release.hasUpdate);
            } else {
                out.put("version", cachedVersion);
                out.put("tag", cachedTag);
                out.put("apkName", "");
                out.put("apkSize", 0L);
                out.put("sha256", "");
                out.put("publishedAt", "");
                out.put("notes", "");
                out.put("releaseUrl", cachedReleaseUrl);
                out.put("hasUpdate", false);
            }
            out.put("downloadedBytes", downloadedBytes);
            out.put("totalBytes", totalBytes > 0 ? totalBytes : (release != null ? release.apkSize : 0L));
            out.put("error", error);
            out.put("checkedAt", checkedAt);
            out.put("canInstall", installAllowed);
            out.put("installedCert", installedCert);
            out.put("apkCert", apkCert);
            return out;
        }
    }

    private static void emit(Context ctx) {
        Map<String, Object> snap = currentSnapshot(ctx);
        for (Listener listener : LISTENERS) {
            listener.onUpdateState(snap);
        }
    }

    public static void maybeAutoCheck(Context ctx) {
        Context app = ctx.getApplicationContext();
        ensureLoaded(app);
        SharedPreferences ui = app.getSharedPreferences(UI_PREFS, Context.MODE_PRIVATE);
        if (!"true".equals(ui.getString("autoCheckUpdate", "false"))) return;
        long now = System.currentTimeMillis();
        synchronized (LOCK) {
            if (checking || downloading || !"idle".equals(state)) return;
            if (checkedAt > 0 && now - checkedAt < AUTO_CHECK_INTERVAL_MS) return;
        }
        runCheck(app, true, null);
    }

    public static void checkNow(Context ctx, Callback done) {
        Context app = ctx.getApplicationContext();
        ensureLoaded(app);
        runCheck(app, false, done);
    }

    private static void runCheck(Context app, boolean silent, Callback done) {
        synchronized (LOCK) {
            if (checking || downloading) {
                if (done != null) done.onDone(currentSnapshot(app));
                return;
            }
            checking = true;
            if (!silent) {
                state = "checking";
                error = "";
                installedCert = "";
                apkCert = "";
            }
        }
        if (!silent) emit(app);

        CHECK_EXEC.execute(() -> {
            try {
                UpdateCheck.ReleaseInfo info = fetchLatest();
                long now = System.currentTimeMillis();
                app.getSharedPreferences(META_PREFS, Context.MODE_PRIVATE).edit()
                        .putLong("checkedAt", now)
                        .putString("latestVersion", info.version)
                        .putString("latestTag", info.tag)
                        .putString("releaseUrl", info.htmlUrl)
                        .apply();

                String nextState;
                String nextInstalled = "";
                String nextApk = "";
                long nextDownloaded = 0;
                long nextTotal = info.apkSize;
                String nextError = "";

                if (!info.hasUpdate) {
                    nextState = "upToDate";
                } else {
                    File cached = apkFile(app);
                    if (cached.isFile() && info.sha256 != null && info.sha256.equals(sha256File(cached))) {
                        VerifyResult verified = verifyArchive(app, cached);
                        if (verified.ok) {
                            nextState = "ready";
                            nextDownloaded = cached.length();
                            nextTotal = cached.length();
                        } else if (verified.signatureMismatch) {
                            cached.delete();
                            nextState = "signatureMismatch";
                            nextInstalled = verified.installedCert;
                            nextApk = verified.apkCert;
                        } else {
                            cached.delete();
                            nextState = "available";
                        }
                    } else {
                        nextState = "available";
                    }
                }

                synchronized (LOCK) {
                    release = info;
                    checkedAt = now;
                    cachedVersion = info.version;
                    cachedTag = info.tag;
                    cachedReleaseUrl = info.htmlUrl;
                    state = nextState;
                    error = nextError;
                    installedCert = nextInstalled;
                    apkCert = nextApk;
                    downloadedBytes = nextDownloaded;
                    totalBytes = nextTotal;
                    checking = false;
                }
            } catch (Exception e) {
                synchronized (LOCK) {
                    checking = false;
                    if (silent) {
                        if ("checking".equals(state)) state = "idle";
                    } else {
                        state = "error";
                        error = friendlyError(e);
                    }
                }
            }
            Map<String, Object> snap = currentSnapshot(app);
            if (!silent || !"idle".equals(snap.get("state"))) {
                emit(app);
            }
            if (done != null) done.onDone(snap);
        });
    }

    private static UpdateCheck.ReleaseInfo fetchLatest() throws IOException {
        HttpURLConnection conn = openSecureConnection(
                UpdateCheck.API_URL, true, "application/vnd.github+json");
        String json;
        try {
            int code = conn.getResponseCode();
            if (code == 403 || code == 429) {
                throw new IOException("GitHub 请求过于频繁，请稍后再试。");
            }
            if (code < 200 || code >= 300) {
                throw new IOException("未能获取发布信息（HTTP " + code + "）。");
            }
            json = readBounded(conn.getInputStream(), UpdateCheck.MAX_META_BYTES);
        } finally {
            conn.disconnect();
        }
        UpdateCheck.ReleaseInfo info = UpdateCheck.parseReleaseJson(
                json, BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE, null);
        if (info.sumsUrl != null) {
            try {
                HttpURLConnection sumsConn = openSecureConnection(info.sumsUrl, false, "text/plain");
                try {
                    int code = sumsConn.getResponseCode();
                    if (code >= 200 && code < 300) {
                        String sumsText = readBounded(sumsConn.getInputStream(), UpdateCheck.MAX_SUMS_BYTES);
                        info = UpdateCheck.withSumsText(info, sumsText);
                    }
                } finally {
                    sumsConn.disconnect();
                }
            } catch (IllegalArgumentException conflict) {
                throw conflict;
            } catch (IOException ignored) {
                // Keep asset digest if SHA256SUMS.txt fetch failed transiently; fail closed below if null.
            }
        }
        if (info.hasUpdate && (info.sha256 == null || info.sha256.length() != 64)) {
            throw new IllegalArgumentException("发布缺少 SHA-256 校验值，已拒绝下载。");
        }
        return info;
    }

    public static void startDownload(Context ctx) {
        Context app = ctx.getApplicationContext();
        UpdateCheck.ReleaseInfo info;
        synchronized (LOCK) {
            if (downloading || checking) return;
            if (release == null || !release.hasUpdate || release.sha256 == null || release.sha256.length() != 64) {
                state = "error";
                error = "当前没有可校验的新版本，请重新检查更新。";
                emit(app);
                return;
            }
            info = release;
            downloading = true;
            CANCELLED.set(false);
            state = "downloading";
            error = "";
            installedCert = "";
            apkCert = "";
            downloadedBytes = 0;
            totalBytes = info.apkSize;
        }
        emit(app);

        DOWNLOAD_EXEC.execute(() -> {
            File dir = updatesDir(app);
            if (!dir.exists() && !dir.mkdirs()) {
                failDownload(app, "无法创建更新缓存目录。");
                return;
            }
            File part = partFile(app);
            File target = apkFile(app);
            if (part.exists()) part.delete();

            HttpURLConnection conn = null;
            try {
                conn = openSecureConnection(info.apkUrl, false, "application/octet-stream");
                activeDownload = conn;
                int code = conn.getResponseCode();
                if (code < 200 || code >= 300) {
                    throw new IOException("下载失败（HTTP " + code + "）。");
                }
                long expectedLen = info.apkSize;
                long contentLen = conn.getContentLengthLong();
                if (contentLen > UpdateCheck.MAX_APK_BYTES) {
                    throw new IOException("安装包大小超出限制。");
                }
                if (contentLen > 0) {
                    synchronized (LOCK) {
                        totalBytes = contentLen;
                    }
                }

                MessageDigest md = MessageDigest.getInstance("SHA-256");
                long written = 0;
                long lastEmitMs = 0;
                int lastPercent = -1;
                byte[] buffer = new byte[16384];
                try (InputStream in = conn.getInputStream();
                     FileOutputStream out = new FileOutputStream(part)) {
                    int n;
                    while ((n = in.read(buffer)) != -1) {
                        if (CANCELLED.get()) {
                            throw new CancelledException();
                        }
                        written += n;
                        if (written > UpdateCheck.MAX_APK_BYTES) {
                            throw new IOException("安装包体积超出限制。");
                        }
                        md.update(buffer, 0, n);
                        out.write(buffer, 0, n);
                        long now = System.currentTimeMillis();
                        long denom = contentLen > 0 ? contentLen : expectedLen;
                        int pct = denom > 0 ? (int) Math.min(100, (written * 100) / denom) : 0;
                        if (now - lastEmitMs >= 200 || (pct >= lastPercent + 2)) {
                            lastEmitMs = now;
                            lastPercent = pct;
                            synchronized (LOCK) {
                                downloadedBytes = written;
                            }
                            emit(app);
                        }
                    }
                    out.flush();
                }

                if (CANCELLED.get()) throw new CancelledException();
                synchronized (LOCK) {
                    state = "verifying";
                    downloadedBytes = written;
                }
                emit(app);

                if (expectedLen > 0 && written != expectedLen) {
                    part.delete();
                    failDownload(app, "安装包大小不匹配，已删除下载文件。");
                    return;
                }
                String actualSha = hex(md.digest());
                if (!info.sha256.equals(actualSha)) {
                    part.delete();
                    failDownload(app, "SHA-256 校验未通过，已删除下载文件。");
                    return;
                }

                VerifyResult verified = verifyArchive(app, part);
                if (!verified.ok) {
                    part.delete();
                    if (verified.signatureMismatch) {
                        synchronized (LOCK) {
                            downloading = false;
                            state = "signatureMismatch";
                            installedCert = verified.installedCert;
                            apkCert = verified.apkCert;
                            error = "签名证书与当前安装版本不一致，无法覆盖升级。";
                        }
                        emit(app);
                        return;
                    }
                    failDownload(app, verified.reason);
                    return;
                }

                if (target.exists() && !target.delete()) {
                    part.delete();
                    failDownload(app, "无法替换缓存安装包。");
                    return;
                }
                if (!part.renameTo(target)) {
                    part.delete();
                    failDownload(app, "无法保存已校验的安装包。");
                    return;
                }
                synchronized (LOCK) {
                    downloading = false;
                    state = "ready";
                    downloadedBytes = target.length();
                    totalBytes = target.length();
                    error = "";
                }
                emit(app);
            } catch (CancelledException ignored) {
                part.delete();
                synchronized (LOCK) {
                    downloading = false;
                    state = release != null && release.hasUpdate ? "available" : "idle";
                    downloadedBytes = 0;
                    error = "";
                }
                emit(app);
            } catch (Exception e) {
                part.delete();
                if (CANCELLED.get()) {
                    synchronized (LOCK) {
                        downloading = false;
                        state = release != null && release.hasUpdate ? "available" : "idle";
                        downloadedBytes = 0;
                        error = "";
                    }
                    emit(app);
                } else {
                    failDownload(app, friendlyError(e));
                }
            } finally {
                activeDownload = null;
                if (conn != null) conn.disconnect();
            }
        });
    }

    public static void cancelDownload() {
        CANCELLED.set(true);
        HttpURLConnection conn = activeDownload;
        if (conn != null) {
            try {
                conn.disconnect();
            } catch (RuntimeException ignored) {}
        }
    }

    public static String install(Activity activity) {
        Context app = activity.getApplicationContext();
        UpdateCheck.ReleaseInfo info;
        synchronized (LOCK) {
            info = release;
        }
        File file = apkFile(app);
        if (info == null || !file.isFile() || info.sha256 == null || !info.sha256.equals(sha256File(file))) {
            file.delete();
            synchronized (LOCK) {
                state = info != null && info.hasUpdate ? "available" : "idle";
                downloadedBytes = 0;
                error = "安装包缺失或已变更，请重新下载。";
            }
            emit(app);
            return "missing";
        }
        if (!canInstall(app)) {
            try {
                Intent settings = new Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:" + activity.getPackageName()));
                activity.startActivity(settings);
            } catch (ActivityNotFoundException | SecurityException unavailable) {
                return "error";
            }
            return "permissionRequired";
        }
        try {
            Uri uri = UpdateFileProvider.apkUri(app);
            Intent intent = new Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
            activity.startActivity(intent);
            return "started";
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            return "error";
        }
    }

    private static void failDownload(Context app, String message) {
        synchronized (LOCK) {
            downloading = false;
            state = "error";
            error = message;
            downloadedBytes = 0;
        }
        emit(app);
    }

    private static HttpURLConnection openSecureConnection(
            String initialUrl, boolean metadata, String accept) throws IOException {
        String current = initialUrl;
        for (int hop = 0; hop <= MAX_REDIRECTS; hop++) {
            boolean allowed = metadata
                    ? UpdateCheck.isAllowedMetadataUrl(current)
                    : UpdateCheck.isAllowedDownloadUrl(current);
            if (!allowed) {
                throw new IOException("已拦截不受信任的请求地址。");
            }
            HttpURLConnection conn = (HttpURLConnection) new URL(current).openConnection();
            conn.setInstanceFollowRedirects(false);
            conn.setConnectTimeout(10_000);
            conn.setReadTimeout(metadata ? 20_000 : 30_000);
            conn.setRequestProperty("Accept", accept);
            conn.setRequestProperty("User-Agent", "Phanthy-Pocket/" + BuildConfig.VERSION_NAME);
            if (!"https".equalsIgnoreCase(conn.getURL().getProtocol())) {
                conn.disconnect();
                throw new IOException("仅允许 HTTPS 连接。");
            }
            int code = conn.getResponseCode();
            if (code == HttpURLConnection.HTTP_MOVED_PERM
                    || code == HttpURLConnection.HTTP_MOVED_TEMP
                    || code == HttpURLConnection.HTTP_SEE_OTHER
                    || code == 307
                    || code == 308) {
                String location = conn.getHeaderField("Location");
                conn.disconnect();
                if (location == null || location.isEmpty()) {
                    throw new IOException("服务器重定向地址无效。");
                }
                current = URI.create(current).resolve(location).toString();
                continue;
            }
            return conn;
        }
        throw new IOException("重定向次数过多。");
    }

    private static String readBounded(InputStream in, int maxBytes) throws IOException {
        try (InputStream stream = in; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buf = new byte[4096];
            int total = 0;
            int n;
            while ((n = stream.read(buf)) != -1) {
                total += n;
                if (total > maxBytes) {
                    throw new IOException("响应内容超出大小限制。");
                }
                out.write(buf, 0, n);
            }
            return out.toString(StandardCharsets.UTF_8.name());
        }
    }

    private static String sha256File(File file) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] buf = new byte[16384];
            try (FileInputStream in = new FileInputStream(file)) {
                int n;
                while ((n = in.read(buf)) != -1) {
                    md.update(buf, 0, n);
                }
            }
            return hex(md.digest());
        } catch (Exception ignored) {
            return "";
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder sb = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) {
            sb.append(String.format(Locale.ROOT, "%02x", b & 0xff));
        }
        return sb.toString();
    }

    private static String shortHex(Set<String> certs) {
        if (certs.isEmpty()) return "";
        String first = certs.iterator().next();
        return first.length() > 16 ? first.substring(0, 16) : first;
    }

    private static Set<String> certDigests(PackageInfo info) {
        if (info == null || info.signingInfo == null) return Collections.emptySet();
        SigningInfo signing = info.signingInfo;
        Signature[] signatures = signing.hasMultipleSigners()
                ? signing.getApkContentsSigners()
                : signing.getSigningCertificateHistory();
        if (signatures == null || signatures.length == 0) return Collections.emptySet();
        Set<String> out = new HashSet<>();
        try {
            for (Signature sig : signatures) {
                MessageDigest md = MessageDigest.getInstance("SHA-256");
                out.add(hex(md.digest(sig.toByteArray())));
            }
        } catch (NoSuchAlgorithmException ignored) {
            return Collections.emptySet();
        }
        return out;
    }

    private static PackageInfo getInstalledInfo(PackageManager pm, String pkg)
            throws PackageManager.NameNotFoundException {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return pm.getPackageInfo(
                    pkg, PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES));
        }
        return getInstalledInfoLegacy(pm, pkg);
    }

    @SuppressWarnings("deprecation")
    private static PackageInfo getInstalledInfoLegacy(PackageManager pm, String pkg)
            throws PackageManager.NameNotFoundException {
        return pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES);
    }

    private static PackageInfo getArchiveInfo(PackageManager pm, String path) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return pm.getPackageArchiveInfo(
                    path, PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES));
        }
        return getArchiveInfoLegacy(pm, path);
    }

    @SuppressWarnings("deprecation")
    private static PackageInfo getArchiveInfoLegacy(PackageManager pm, String path) {
        return pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNING_CERTIFICATES);
    }

    private static VerifyResult verifyArchive(Context ctx, File apk) {
        PackageManager pm = ctx.getPackageManager();
        PackageInfo archive = getArchiveInfo(pm, apk.getAbsolutePath());
        if (archive == null || !ctx.getPackageName().equals(archive.packageName)) {
            return VerifyResult.fail("安装包信息与当前应用不匹配。");
        }
        if (archive.getLongVersionCode() <= BuildConfig.VERSION_CODE) {
            return VerifyResult.fail("安装包版本号未高于当前版本，已拒绝安装。");
        }
        Set<String> installedCerts;
        try {
            installedCerts = certDigests(getInstalledInfo(pm, ctx.getPackageName()));
        } catch (PackageManager.NameNotFoundException missing) {
            return VerifyResult.fail("无法读取当前应用签名信息。");
        }
        Set<String> candidateCerts = certDigests(archive);
        if (installedCerts.isEmpty() || candidateCerts.isEmpty()) {
            return VerifyResult.fail("无法读取安装包签名证书。");
        }
        boolean matched = false;
        for (String cert : candidateCerts) {
            if (installedCerts.contains(cert)) {
                matched = true;
                break;
            }
        }
        if (!matched) {
            return VerifyResult.mismatch(shortHex(installedCerts), shortHex(candidateCerts));
        }
        return VerifyResult.pass();
    }

    private static String friendlyError(Exception e) {
        if (e instanceof IllegalArgumentException && e.getMessage() != null) {
            return e.getMessage();
        }
        if (e instanceof IOException io && io.getMessage() != null) {
            String msg = io.getMessage();
            if (msg.contains("GitHub") || msg.contains("HTTP") || msg.contains("HTTPS")
                    || msg.contains("不受信任") || msg.contains("重定向") || msg.contains("大小")) {
                return msg;
            }
        }
        return "无法连接 GitHub 检查或下载更新，请确认网络或代理后重试。";
    }

    private static final class CancelledException extends IOException {}

    private static final class VerifyResult {
        final boolean ok;
        final boolean signatureMismatch;
        final String reason;
        final String installedCert;
        final String apkCert;

        private VerifyResult(
                boolean ok,
                boolean signatureMismatch,
                String reason,
                String installedCert,
                String apkCert) {
            this.ok = ok;
            this.signatureMismatch = signatureMismatch;
            this.reason = reason;
            this.installedCert = installedCert;
            this.apkCert = apkCert;
        }

        static VerifyResult pass() {
            return new VerifyResult(true, false, "", "", "");
        }

        static VerifyResult fail(String reason) {
            return new VerifyResult(false, false, reason, "", "");
        }

        static VerifyResult mismatch(String installed, String apk) {
            return new VerifyResult(false, true, "", installed, apk);
        }
    }
}
