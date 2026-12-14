package io.github.kouzakiumi.pcldesk;

import android.content.res.AssetManager;
import android.webkit.WebResourceResponse;

import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/** Serves unmodified @phanthy/phanthy-codeo 0.2.21 browser files on their
 * original loopback origin. Only names from our bundled index may be opened. */
final class OfficialAssets {
    static final String INDEX = "index.html";
    static final String DENY = "";
    private static final Pattern NAME = Pattern.compile("(?:assets/)?[a-zA-Z0-9_-][a-zA-Z0-9_.-]*");
    private static final Set<String> API = new HashSet<>(Arrays.asList(
            "agent", "api", "auth", "command", "config", "doc", "event", "experimental", "file",
            "find", "formatter", "global", "instance", "log", "lsp", "mcp", "path", "permission",
            "project", "provider", "pty", "question", "session", "skill", "sync", "tui", "vcs"));
    // SHA-256 of the original inline oc-theme-preload-script, excluding tags.
    private static final String THEME = "sha256-jURJv6M3UYb5GqNE3+c1I0SvGlqS1+LmHVWtqFsefBk=";
    private final Set<String> names = new HashSet<>();

    OfficialAssets(InputStream index) throws IOException {
        try (BufferedReader lines = new BufferedReader(new InputStreamReader(index, StandardCharsets.UTF_8))) {
            String name;
            while ((name = lines.readLine()) != null) {
                if (name.isEmpty()) continue;
                if (!NAME.matcher(name).matches() || !names.add(name)) {
                    throw new IOException("本机界面资源清单无效。");
                }
            }
        }
        if (!names.contains(INDEX)) throw new IOException("本机界面缺少入口。");
    }

    // null lets Chromium handle the real API (including request bodies, SSE,
    // and HTTP authentication). Never synthesize a fetch or forward headers.
    String route(String method, String rawPath, boolean main) {
        if (rawPath == null || !rawPath.startsWith("/") || rawPath.contains("//")
                || rawPath.contains("\\") || rawPath.contains("/../") || rawPath.contains("/./")) return DENY;
        String name = rawPath.substring(1);
        if (!"GET".equals(method) && !"HEAD".equals(method)) return null;
        if (names.contains(name)) return name;
        int separator = name.indexOf('/');
        String group = separator < 0 ? name : name.substring(0, separator);
        if (API.contains(group)) return null;
        if ("assets".equals(group) || !main) return DENY;
        // OpenCode client-side routes include an encoded directory and session ID.
        return INDEX;
    }

    static String mime(String name) {
        String ext = name.substring(name.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
        return switch (ext) {
            case "html" -> "text/html";
            case "js", "mjs" -> "text/javascript";
            case "css" -> "text/css";
            case "webmanifest" -> "application/manifest+json";
            case "json" -> "application/json";
            case "wasm" -> "application/wasm";
            case "svg" -> "image/svg+xml";
            case "ico" -> "image/x-icon";
            case "png" -> "image/png";
            case "woff", "woff2", "ttf" -> "font/" + ext;
            case "aac" -> "audio/aac";
            case "mp4" -> "video/mp4";
            default -> "application/octet-stream";
        };
    }

    WebResourceResponse response(AssetManager assets, String name, boolean head, int port) throws IOException {
        if (!names.contains(name)) throw new IOException("本机界面资源不存在。");
        Map<String, String> headers = new HashMap<>();
        headers.put("Cache-Control", "no-store");
        headers.put("X-Content-Type-Options", "nosniff");
        headers.put("Referrer-Policy", "no-referrer");
        if (INDEX.equals(name)) {
            headers.put("Content-Security-Policy", "default-src 'self'; object-src 'none'; base-uri 'self'; " +
                    "frame-src 'none'; form-action 'self'; script-src 'self' 'wasm-unsafe-eval' '" + THEME +
                    "'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; " +
                    "media-src 'self' data: blob:; worker-src 'self' blob:; connect-src 'self' ws://127.0.0.1:" +
                    port + " data: blob:");
        }
        String type = mime(name);
        String charset = type.startsWith("text/") || type.endsWith("json") || type.endsWith("+xml")
                ? "UTF-8" : null;
        InputStream body = head ? new ByteArrayInputStream(new byte[0]) :
                assets.open("web/" + name, AssetManager.ACCESS_STREAMING);
        return new WebResourceResponse(type, charset, 200, "OK", headers, body);
    }
}
