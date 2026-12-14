package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.graphics.Bitmap;
import android.view.View;
import android.webkit.ConsoleMessage;
import android.webkit.CookieManager;
import android.webkit.HttpAuthHandler;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebStorage;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.WebViewDatabase;

import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.BindException;
import java.net.ConnectException;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.ServerSocket;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.Collections;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Consumer;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** A single ephemeral loopback connection. Never stores Phanthy login data. */
final class LocalPage {
    private static final String HOST = "127.0.0.1";
    private static final String REALM = "Secure Area";
    private static final Pattern PAIR = Pattern.compile("PCLO-([1-9][0-9]{4})-([0-9a-f]{24})");
    private static final String USER = "phanthy-codeo";
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final String HEX = "0123456789abcdef";
    // Clearing WebViewDatabase does not clear Chromium's in-memory Basic cache.
    // Never open a second, different pairing on a used origin in this process.
    // Only one-way fingerprints are retained for the lifetime of the process.
    private static final ConcurrentHashMap<Integer, byte[]> USED_PORTS = new ConcurrentHashMap<>();

    private static final Pattern AUTH_QUERY = Pattern.compile("(?:^|&)auth_token(?:=|&|$)");
    private static final Pattern SESSION = Pattern.compile("ses_[A-Za-z0-9_-]{1,128}");
    private static final String HEALTH = "/global/health";

    final int port;
    final String password;
    final boolean codeo = true;
    private final String authority;
    private final String origin;
    private boolean storagePrepared;

    private LocalPage(int port, String password) {
        this.port = port;
        this.password = password;
        authority = HOST + ":" + port;
        origin = "http://" + authority;
    }

    static LocalPage parse(String pair) {
        Matcher match = PAIR.matcher(pair == null ? "" : pair);
        if (!match.matches()) throw new IllegalArgumentException("请粘贴完整的本机配对串。");
        int port = Integer.parseInt(match.group(1));
        if (port > 65535) throw new IllegalArgumentException("配对串中的端口无效。");
        return new LocalPage(port, match.group(2));
    }

    /** On the worker thread. The launcher still needs to handle a bind race. */
    static LocalPage fresh() throws IOException {
        InetAddress loopback = InetAddress.getByAddress(new byte[] {127, 0, 0, 1});
        for (int i = 0; i < 32; i++) {
            int port = 49152 + RANDOM.nextInt(16384);
            if (USED_PORTS.containsKey(port)) continue;
            try (ServerSocket probe = new ServerSocket()) {
                probe.setReuseAddress(false);
                probe.bind(new InetSocketAddress(loopback, port), 1);
            } catch (BindException inUse) {
                continue;
            }
            byte[] bytes = new byte[12];
            RANDOM.nextBytes(bytes);
            StringBuilder password = new StringBuilder(24);
            for (byte b : bytes) {
                password.append(HEX.charAt((b >>> 4) & 15)).append(HEX.charAt(b & 15));
            }
            return new LocalPage(port, password.toString());
        }
        throw new IOException("本机端口暂时不可用，请重新启动。");
    }

    boolean reserveWebOrigin() {
        try {
            byte[] fingerprint = MessageDigest.getInstance("SHA-256")
                    .digest((USER + ":" + password).getBytes(StandardCharsets.US_ASCII));
            byte[] prior = USED_PORTS.putIfAbsent(port, fingerprint);
            return prior == null || MessageDigest.isEqual(prior, fingerprint);
        } catch (NoSuchAlgorithmException unavailable) {
            throw new AssertionError(unavailable);
        }
    }

    private boolean healthy(String body) {
        // Only inspect the public transport metadata. Never log the response
        // or an exception from the JSON parser: optional fields may be private.
        try {
            JSONTokener tokens = new JSONTokener(body);
            Object parsed = tokens.nextValue();
            if (!(parsed instanceof JSONObject json) || tokens.nextClean() != 0) return false;
            return Boolean.TRUE.equals(json.opt("healthy"))
                    && ("0.2.21".equals(json.opt("version")) || "0.2.20".equals(json.opt("version")))
                    && USER.equals(json.opt("backend"))
                    && Integer.valueOf(2).equals(json.opt("protocolVersion"));
        } catch (JSONException invalid) {
            return false;
        }
    }

    /** Exactly one authenticated loopback probe. Call off the main thread. */
    boolean ready() throws IOException {
        HttpURLConnection http = (HttpURLConnection)
                new URL(origin + HEALTH).openConnection(Proxy.NO_PROXY);
        try {
            http.setInstanceFollowRedirects(false);
            http.setUseCaches(false);
            http.setConnectTimeout(400);
            http.setReadTimeout(1000);
            http.setRequestProperty("Accept", "application/json");
            http.setRequestProperty("Accept-Encoding", "identity");
            http.setRequestProperty("Connection", "close");
            http.setRequestProperty("Cache-Control", "no-store");
            String basic = Base64.getEncoder().encodeToString(
                    (USER + ":" + password).getBytes(StandardCharsets.US_ASCII));
            http.setRequestProperty("Authorization", "Basic " + basic);
            int status = http.getResponseCode();
            if (status == 401 || status == 403) throw new IOException("本机认证失败，请使用当前服务的配对串。");
            if (status != 200) throw new IOException("本机服务未通过健康检查，HTTP " + status + "。");
            try (InputStream body = http.getInputStream()) {
                long deadline = System.nanoTime() + 1_000_000_000L;
                byte[] buf = new byte[8192];
                int len = 0;
                while (len < buf.length) {
                    int n = body.read(buf, len, buf.length - len);
                    if (n < 0) break;
                    len += n;
                    if (System.nanoTime() - deadline > 0) return false;
                }
                if (len == buf.length || !healthy(new String(buf, 0, len, StandardCharsets.UTF_8))) {
                    throw new IOException("本机服务的状态或版本不匹配，请检查启动方式和配对串。");
                }
                return true;
            }
        } catch (ConnectException | SocketTimeoutException waiting) {
            return false;
        } finally {
            http.disconnect();
        }
    }

    boolean sameOrigin(String url) {
        if (url == null) return false;
        try {
            URI uri = new URI(url);
            return "http".equals(uri.getScheme()) && authority.equals(uri.getRawAuthority())
                    && HOST.equals(uri.getHost()) && port == uri.getPort()
                    && (uri.getQuery() == null || !AUTH_QUERY.matcher(uri.getQuery()).find())
                    && uri.getRawUserInfo() == null && !uri.getRawPath().startsWith("//");
        } catch (URISyntaxException invalid) {
            return false;
        }
    }

    // Codeo's /:dir/session/:id uses unpadded base64url of the UTF-8 directory.
    // Only build a local SPA route. Flutter never supplies a URL or an origin.
    String entry(String directory, String sessionID) {
        if (directory == null || directory.length() > 4096 || !directory.startsWith("/")
                || directory.startsWith("//") || directory.chars().anyMatch(Character::isISOControl)
                || sessionID == null || !SESSION.matcher(sessionID).matches()) return origin + "/";
        String dir = Base64.getUrlEncoder().withoutPadding().encodeToString(
                directory.getBytes(StandardCharsets.UTF_8));
        return origin + "/" + dir + "/session/" + sessionID;
    }

    boolean uiHistory(String url) {
        return sameOrigin(url) && !HEALTH.equals(URI.create(url).getPath());
    }

    /** Main thread only. This profile is dedicated to the loopback UI.
     * Phanthy's account login must stay in the external system browser. */
    WebView view(Activity a, Consumer<String> error) {
        return view(a, error, null, null);
    }

    WebView view(Activity a, Consumer<String> error, String directory, String sessionID) {
        return view(a,error,directory,sessionID,null);
    }
    WebView view(Activity a, Consumer<String> error, String directory, String sessionID, WebChoice choice) {
        WebView.setWebContentsDebuggingEnabled(false);
        WebView page = new WebView(a);
        if (!reserveWebOrigin()) {
            page.post(() -> error.accept("本机端口曾用于其他配对，请重启服务并使用新配对串。"));
            return page;
        }
        page.setSaveEnabled(false);
        page.setSaveFromParentEnabled(false);
        page.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        page.clearHistory();
        page.clearCache(true);
        // Clear stale data for a newly paired origin only. Reopening this same
        // private UI must not erase the active model or the user's draft.
        if(!storagePrepared) {
            WebStorage.getInstance().deleteOrigin(origin);
            storagePrepared=true;
        }
        WebViewDatabase.getInstance(a).clearHttpAuthUsernamePassword();
        CookieManager.getInstance().setAcceptThirdPartyCookies(page, false);

        WebSettings settings = page.getSettings();
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setSupportMultipleWindows(true); // No window creation handler.
        settings.setGeolocationEnabled(false);
        settings.setDomStorageEnabled(true);
        final String initial = origin + HEALTH;
        final String destination = entry(directory, sessionID);
        page.setVisibility(View.INVISIBLE);
        settings.setJavaScriptEnabled(false);
        page.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onConsoleMessage(ConsoleMessage message) {
                return true; // Do not mirror Web UI console output to logcat.
            }
        });
        page.setWebViewClient(new WebViewClient() {
            private boolean pending = true;
            private boolean answered;
            private boolean failed;
            private boolean priming = true;
            private boolean awaitingUi = true;
            private OfficialAssets assets;

            private synchronized OfficialAssets assets() throws IOException {
                if (assets == null) assets = new OfficialAssets(a.getAssets().open("web-index.txt"));
                return assets;
            }

            private void fail(String message) {
                pending = false;
                if (!failed) {
                    failed = true;
                    error.accept(message);
                }
            }

            @Override public boolean shouldOverrideUrlLoading(WebView web, WebResourceRequest request) {
                return !sameOrigin(request.getUrl().toString());
            }

            @Override public WebResourceResponse shouldInterceptRequest(WebView web, WebResourceRequest request) {
                if (sameOrigin(request.getUrl().toString())) {
                    String path = request.getUrl().getEncodedPath();
                    try {
                        OfficialAssets ui = assets();
                        String name = ui.route(request.getMethod(), path, request.isForMainFrame());
                        if (name == null) return null;
                        if (!OfficialAssets.DENY.equals(name)) {
                            return ui.response(a.getAssets(), name, "HEAD".equals(request.getMethod()), port);
                        }
                    } catch (IOException unavailable) {
                        a.runOnUiThread(() -> fail("本机界面资源缺失，请检查安装包。"));
                    }
                }
                return new WebResourceResponse("text/plain", "UTF-8", 403, "Forbidden",
                        Collections.emptyMap(), new ByteArrayInputStream(new byte[0]));
            }

            @Override public void onPageStarted(WebView web, String url, Bitmap icon) {
                if (!initial.equals(url)) pending = false;
                if (!sameOrigin(url) || (priming && !initial.equals(url))) {
                    web.stopLoading();
                    fail("已阻止离开本机服务的页面。");
                }
            }

            @Override public void onReceivedHttpAuthRequest(WebView web, HttpAuthHandler handler,
                                                             String host, String realm) {
                // Android exposes no request port in this callback. Answer only
                // the first challenge while loading the chosen bootstrap URL.
                String url = web.getUrl();
                if (web == page && pending && !answered && REALM.equals(realm)
                        && (HOST.equals(host) || authority.equals(host))
                        && (url == null || initial.equals(url))) {
                    answered = true;
                    handler.proceed(USER, password);
                } else {
                    handler.cancel();
                    if (pending) fail("本机认证挑战不匹配，请重新连接。");
                }
            }

            @Override public void onPageCommitVisible(WebView web, String url) {
                pending = false;
            }

            @Override public void onPageFinished(WebView web, String url) {
                pending = false;
                if (failed) return;
                if (priming) {
                    if (!initial.equals(url)) {
                        fail("本机服务打开了意外页面，请重新连接。");
                        return;
                    }
                    // A native HTTP probe does not warm Chromium's Basic cache.
                    // Hide the JSON page and never put a password into its URL.
                    priming = false;
                    web.clearHistory();
                    settings.setJavaScriptEnabled(true);
                    if(choice==null)web.loadUrl(destination);
                    else choice.prepare(web,destination,target->{
                        if(!failed&&web==page&&initial.equals(web.getUrl())&&sameOrigin(target))web.loadUrl(target);
                    });
                    return;
                }
                if (awaitingUi && sameOrigin(url) && !initial.equals(url)) {
                    awaitingUi = false;
                    // The health document was current when history was first
                    // cleared. Drop it once more after navigating to the UI.
                    web.clearHistory();
                    web.postVisualStateCallback(1, new WebView.VisualStateCallback() {
                        @Override public void onComplete(long requestId) {
                            if (!failed && web.isAttachedToWindow()) web.setVisibility(View.VISIBLE);
                        }
                    });
                }
            }

            @Override public void onReceivedError(WebView web, WebResourceRequest request, WebResourceError reason) {
                if (request.isForMainFrame()) fail("无法加载本机界面，请确认本机服务仍在运行。");
            }

            @Override public void onReceivedHttpError(WebView web, WebResourceRequest request,
                                                       WebResourceResponse response) {
                if (request.isForMainFrame()) fail("本机界面加载失败，HTTP " + response.getStatusCode() + "。");
            }
        });
        page.loadUrl(initial);
        return page;
    }
}
