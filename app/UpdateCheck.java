package io.github.kouzakiumi.pcldesk;

import java.net.URI;
import java.net.URISyntaxException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Pure Java 17 release metadata parser and security validator. */
public final class UpdateCheck {
    public static final String REPO = "KouzakiUmi/Phanthy-Pocket";
    public static final String API_URL = "https://api.github.com/repos/" + REPO + "/releases/latest";
    public static final String RELEASES_PAGE = "https://github.com/" + REPO + "/releases/latest";
    public static final String PUBLIC_CERT_SHA256 = "04d324931dea0920ab0fe8792572db43d6842e09d109f075d5766b1cc36037a2";
    public static final int MAX_META_BYTES = 512 * 1024;
    public static final int MAX_SUMS_BYTES = 16 * 1024;
    public static final long MAX_APK_BYTES = 512L * 1024 * 1024;

    private static final String OWNER_MARK = "<!-- phanthy-pocket:android-release -->";
    private static final Pattern SEMVER = Pattern.compile("^v?((?:0|[1-9][0-9]*)\\.(?:0|[1-9][0-9]*)\\.(?:0|[1-9][0-9]*))$");
    private static final Pattern TAG_SEMVER = Pattern.compile("^v((?:0|[1-9][0-9]*)\\.(?:0|[1-9][0-9]*)\\.(?:0|[1-9][0-9]*))$");
    private static final Pattern BODY_CODE = Pattern.compile("版本代码\\s+([0-9]+)");
    private static final Pattern HEX64 = Pattern.compile("^[0-9a-fA-F]{64}$");
    private static final Pattern SUM_LINE = Pattern.compile("^([0-9a-fA-F]{64})[ \\t]+(.+)$");
    private static final Pattern HOST_LABEL = Pattern.compile("^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$");
    private static final int MAX_JSON_DEPTH = 32;
    private static final int MAX_NOTES_CHARS = 8000;

    private UpdateCheck() {}

    public static final class ReleaseInfo {
        public final String version;
        public final String tag;
        public final int versionCode;
        public final String apkName;
        public final String apkUrl;
        public final long apkSize;
        public final String sha256;
        public final String sumsUrl;
        public final String htmlUrl;
        public final String publishedAt;
        public final String notes;
        public final boolean hasUpdate;

        public ReleaseInfo(
                String version,
                String tag,
                int versionCode,
                String apkName,
                String apkUrl,
                long apkSize,
                String sha256,
                String sumsUrl,
                String htmlUrl,
                String publishedAt,
                String notes,
                boolean hasUpdate) {
            this.version = version;
            this.tag = tag;
            this.versionCode = versionCode;
            this.apkName = apkName;
            this.apkUrl = apkUrl;
            this.apkSize = apkSize;
            this.sha256 = sha256;
            this.sumsUrl = sumsUrl;
            this.htmlUrl = htmlUrl;
            this.publishedAt = publishedAt;
            this.notes = notes;
            this.hasUpdate = hasUpdate;
        }
    }

    public static int[] parseSemver(String raw) {
        if (raw == null) return null;
        Matcher m = SEMVER.matcher(raw.trim());
        if (!m.matches()) return null;
        String[] parts = m.group(1).split("\\.");
        try {
            return new int[] {
                Integer.parseInt(parts[0]),
                Integer.parseInt(parts[1]),
                Integer.parseInt(parts[2])
            };
        } catch (NumberFormatException overflow) {
            return null;
        }
    }

    public static int compareSemver(String a, String b) {
        int[] va = parseSemver(a);
        int[] vb = parseSemver(b);
        if (va == null || vb == null) {
            throw new IllegalArgumentException("版本号格式无效");
        }
        for (int i = 0; i < 3; i++) {
            int cmp = Integer.compare(va[i], vb[i]);
            if (cmp != 0) return cmp;
        }
        return 0;
    }

    public static boolean isNewer(
            String candidateVersion, int candidateCode, String currentVersion, int currentCode) {
        int[] candidate = parseSemver(candidateVersion);
        if (candidate == null) return false;
        int[] current = parseSemver(currentVersion);
        if (current == null) {
            return currentCode > 0 && candidateCode > currentCode;
        }
        for (int i = 0; i < 3; i++) {
            int cmp = Integer.compare(candidate[i], current[i]);
            if (cmp != 0) return cmp > 0;
        }
        return candidateCode > 0 && currentCode > 0 && candidateCode > currentCode;
    }

    private static URI parseHttpsUri(String url) {
        if (url == null || url.isEmpty() || url.length() > 4096) return null;
        for (int i = 0; i < url.length(); i++) {
            char c = url.charAt(i);
            if (c <= 32 || c == 127 || c == '\\') return null;
        }
        URI uri;
        try {
            uri = new URI(url);
        } catch (URISyntaxException bad) {
            return null;
        }
        if (!"https".equalsIgnoreCase(uri.getScheme())) return null;
        if (uri.getRawUserInfo() != null) return null;
        String authority = uri.getRawAuthority();
        if (authority == null || authority.isEmpty() || authority.indexOf('@') >= 0) return null;
        int port = uri.getPort();
        if (port != -1 && port != 443) return null;
        String host = uri.getHost();
        if (host == null || host.isEmpty()) return null;
        String rawPath = uri.getRawPath();
        if (rawPath == null || rawPath.isEmpty() || rawPath.contains("..") || rawPath.indexOf('\\') >= 0) {
            return null;
        }
        return uri;
    }

    public static boolean isAllowedMetadataUrl(String url) {
        URI uri = parseHttpsUri(url);
        if (uri == null) return false;
        if (uri.getRawQuery() != null || uri.getRawFragment() != null) return false;
        String host = uri.getHost().toLowerCase(Locale.ROOT);
        return "api.github.com".equals(host)
                && ("/repos/" + REPO + "/releases/latest").equals(uri.getRawPath());
    }

    public static boolean isAllowedDownloadUrl(String url) {
        URI uri = parseHttpsUri(url);
        if (uri == null) return false;
        if (uri.getRawFragment() != null) return false;
        String host = uri.getHost().toLowerCase(Locale.ROOT);
        String path = uri.getRawPath();
        if ("github.com".equals(host)) {
            return path.startsWith("/" + REPO + "/releases/download/");
        }
        String suffix = ".githubusercontent.com";
        if (host.endsWith(suffix)) {
            String prefix = host.substring(0, host.length() - suffix.length());
            if (prefix.isEmpty()) return false;
            String[] labels = prefix.split("\\.", -1);
            for (String label : labels) {
                if (!HOST_LABEL.matcher(label).matches()) return false;
            }
            return true;
        }
        return false;
    }

    public static boolean isAllowedReleasePageUrl(String url) {
        URI uri = parseHttpsUri(url);
        if (uri == null) return false;
        String host = uri.getHost().toLowerCase(Locale.ROOT);
        String path = uri.getRawPath();
        String base = "/" + REPO + "/releases";
        return "github.com".equals(host) && (path.equals(base) || path.startsWith(base + "/"));
    }

    public static String normalizeDigest(String raw) {
        if (raw == null) return null;
        String s = raw.trim();
        if (s.regionMatches(true, 0, "sha256:", 0, 7)) {
            s = s.substring(7);
        }
        if (!HEX64.matcher(s).matches()) return null;
        return s.toLowerCase(Locale.ROOT);
    }

    public static String parseSha256Sums(String sumsText, String filename) {
        if (sumsText == null || filename == null || filename.isEmpty()) return null;
        String found = null;
        String[] lines = sumsText.split("\\n");
        for (String rawLine : lines) {
            String line = rawLine.endsWith("\r")
                    ? rawLine.substring(0, rawLine.length() - 1)
                    : rawLine;
            if (line.isEmpty()) continue;
            Matcher m = SUM_LINE.matcher(line);
            if (!m.matches()) continue;
            if (!filename.equals(m.group(2))) continue;
            String digest = m.group(1).toLowerCase(Locale.ROOT);
            if (found != null && !found.equals(digest)) {
                return null;
            }
            found = digest;
        }
        return found;
    }

    public static String resolveExpectedSha256(String assetDigest, String sumsSha256) {
        String a = null;
        if (assetDigest != null && !assetDigest.trim().isEmpty()) {
            a = normalizeDigest(assetDigest);
            if (a == null) throw new IllegalArgumentException("安装包校验值格式无效");
        }
        String b = null;
        if (sumsSha256 != null && !sumsSha256.trim().isEmpty()) {
            b = normalizeDigest(sumsSha256);
            if (b == null) throw new IllegalArgumentException("校验清单格式无效");
        }
        if (a != null && b != null && !a.equals(b)) {
            throw new IllegalArgumentException("安装包校验值不一致");
        }
        return a != null ? a : b;
    }

    public static String sanitizeNotes(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        String cleaned = raw.replace(OWNER_MARK, "");
        StringBuilder out = new StringBuilder(Math.min(cleaned.length(), MAX_NOTES_CHARS));
        for (int i = 0; i < cleaned.length(); i++) {
            char c = cleaned.charAt(i);
            if (c == '\r' || c == 127) continue;
            if (c < 32 && c != '\n' && c != '\t') continue;
            out.append(c);
            if (out.length() >= MAX_NOTES_CHARS) break;
        }
        return out.toString().trim();
    }

    public static ReleaseInfo parseReleaseJson(
            String json, String currentVersion, int currentCode, String sumsText) {
        if (json == null || json.isEmpty()) {
            throw new IllegalArgumentException("发布信息为空");
        }
        Object parsed = new JsonParser(json).parse();
        if (!(parsed instanceof Map<?, ?> obj)) {
            throw new IllegalArgumentException("发布信息格式无效");
        }
        if (Boolean.TRUE.equals(obj.get("draft")) || Boolean.TRUE.equals(obj.get("prerelease"))) {
            throw new IllegalArgumentException("最新条目不是正式发布");
        }
        String tag = asString(obj.get("tag_name"));
        if (tag == null) throw new IllegalArgumentException("缺少发布标签");
        Matcher tagMatch = TAG_SEMVER.matcher(tag.trim());
        if (!tagMatch.matches()) {
            throw new IllegalArgumentException("发布标签格式无效");
        }
        String version = tagMatch.group(1);
        tag = tag.trim();
        String body = asString(obj.get("body"));
        int versionCode = 0;
        if (body != null) {
            Matcher cm = BODY_CODE.matcher(body);
            if (cm.find()) {
                try {
                    long code = Long.parseLong(cm.group(1));
                    if (code > 0 && code <= Integer.MAX_VALUE) {
                        versionCode = (int) code;
                    }
                } catch (NumberFormatException ignored) {
                    versionCode = 0;
                }
            }
        }
        String apkName = "Phanthy-Pocket-" + version + "-arm64.apk";
        String apkUrl = null;
        long apkSize = 0;
        String assetDigest = null;
        String sumsUrl = null;

        Object rawAssets = obj.get("assets");
        if (rawAssets instanceof List<?> assets) {
            for (Object entry : assets) {
                if (!(entry instanceof Map<?, ?> asset)) continue;
                String state = asString(asset.get("state"));
                if (state != null && !"uploaded".equals(state)) continue;
                String name = asString(asset.get("name"));
                if (name == null) continue;
                String url = asString(asset.get("browser_download_url"));
                if (apkName.equals(name)) {
                    if (!isAllowedDownloadUrl(url)) {
                        throw new IllegalArgumentException("安装包下载地址不受信任");
                    }
                    long size = asLong(asset.get("size"));
                    if (size <= 0 || size > MAX_APK_BYTES) {
                        throw new IllegalArgumentException("安装包大小异常");
                    }
                    apkUrl = url;
                    apkSize = size;
                    assetDigest = asString(asset.get("digest"));
                } else if ("SHA256SUMS.txt".equals(name) && isAllowedDownloadUrl(url)) {
                    long size = asLong(asset.get("size"));
                    if (size <= 0 || size <= MAX_SUMS_BYTES) {
                        sumsUrl = url;
                    }
                }
            }
        }
        if (apkUrl == null) {
            throw new IllegalArgumentException("未找到对应版本的 ARM64 安装包");
        }
        String sumsSha256 = parseSha256Sums(sumsText, apkName);
        String expectedSha256 = resolveExpectedSha256(assetDigest, sumsSha256);
        String htmlUrl = asString(obj.get("html_url"));
        if (!isAllowedReleasePageUrl(htmlUrl)) {
            htmlUrl = RELEASES_PAGE;
        }
        String publishedAt = asString(obj.get("published_at"));
        if (publishedAt == null) publishedAt = "";
        String notes = sanitizeNotes(body);
        boolean hasUpdate = isNewer(version, versionCode, currentVersion, currentCode);
        return new ReleaseInfo(
                version,
                tag,
                versionCode,
                apkName,
                apkUrl,
                apkSize,
                expectedSha256,
                sumsUrl,
                htmlUrl,
                publishedAt,
                notes,
                hasUpdate);
    }

    public static ReleaseInfo withSumsText(ReleaseInfo base, String sumsText) {
        String sumsSha = parseSha256Sums(sumsText, base.apkName);
        String merged = resolveExpectedSha256(base.sha256, sumsSha);
        return new ReleaseInfo(
                base.version,
                base.tag,
                base.versionCode,
                base.apkName,
                base.apkUrl,
                base.apkSize,
                merged,
                base.sumsUrl,
                base.htmlUrl,
                base.publishedAt,
                base.notes,
                base.hasUpdate);
    }

    private static String asString(Object value) {
        return value instanceof String s ? s : null;
    }

    private static long asLong(Object value) {
        if (value instanceof Number n) return n.longValue();
        return -1L;
    }

    /** Minimal strict RFC 8259 JSON parser (no external dependencies). */
    private static final class JsonParser {
        private final String src;
        private int pos;
        private int depth;

        JsonParser(String src) {
            this.src = src;
        }

        Object parse() {
            skipWs();
            Object value = readValue();
            skipWs();
            if (pos != src.length()) {
                throw new IllegalArgumentException("JSON 格式无效");
            }
            return value;
        }

        private void skipWs() {
            while (pos < src.length()) {
                char c = src.charAt(pos);
                if (c == ' ' || c == '\t' || c == '\n' || c == '\r') pos++;
                else break;
            }
        }

        private Object readValue() {
            skipWs();
            if (pos >= src.length()) throw new IllegalArgumentException("JSON 提前结束");
            if (++depth > MAX_JSON_DEPTH) throw new IllegalArgumentException("JSON 嵌套过深");
            try {
                char c = src.charAt(pos);
                return switch (c) {
                    case '{' -> readObject();
                    case '[' -> readArray();
                    case '"' -> readString();
                    case 't' -> readLiteral("true", Boolean.TRUE);
                    case 'f' -> readLiteral("false", Boolean.FALSE);
                    case 'n' -> readLiteral("null", null);
                    default -> readNumber();
                };
            } finally {
                depth--;
            }
        }

        private Map<String, Object> readObject() {
            pos++; // '{'
            Map<String, Object> map = new LinkedHashMap<>();
            skipWs();
            if (peek('}')) {
                pos++;
                return map;
            }
            while (true) {
                skipWs();
                if (!peek('"')) throw new IllegalArgumentException("JSON 键名格式无效");
                String key = readString();
                skipWs();
                expect(':');
                Object value = readValue();
                map.put(key, value);
                skipWs();
                if (peek('}')) {
                    pos++;
                    return map;
                }
                expect(',');
            }
        }

        private List<Object> readArray() {
            pos++; // '['
            List<Object> list = new ArrayList<>();
            skipWs();
            if (peek(']')) {
                pos++;
                return list;
            }
            while (true) {
                list.add(readValue());
                skipWs();
                if (peek(']')) {
                    pos++;
                    return list;
                }
                expect(',');
            }
        }

        private String readString() {
            expect('"');
            StringBuilder out = new StringBuilder();
            while (pos < src.length()) {
                char c = src.charAt(pos++);
                if (c == '"') return out.toString();
                if (c < 0x20) throw new IllegalArgumentException("JSON 字符串含非法控制字符");
                if (c == '\\') {
                    if (pos >= src.length()) throw new IllegalArgumentException("JSON 转义不完整");
                    char esc = src.charAt(pos++);
                    switch (esc) {
                        case '"', '\\', '/' -> out.append(esc);
                        case 'b' -> out.append('\b');
                        case 'f' -> out.append('\f');
                        case 'n' -> out.append('\n');
                        case 'r' -> out.append('\r');
                        case 't' -> out.append('\t');
                        case 'u' -> out.append(readUnicodeEscape());
                        default -> throw new IllegalArgumentException("JSON 转义无效");
                    }
                } else {
                    out.append(c);
                }
            }
            throw new IllegalArgumentException("JSON 字符串未闭合");
        }

        private char readUnicodeEscape() {
            if (pos + 4 > src.length()) throw new IllegalArgumentException("JSON Unicode 转义不完整");
            int code = 0;
            for (int i = 0; i < 4; i++) {
                int d = Character.digit(src.charAt(pos++), 16);
                if (d < 0) throw new IllegalArgumentException("JSON Unicode 转义无效");
                code = (code << 4) | d;
            }
            return (char) code;
        }

        private Object readLiteral(String literal, Object value) {
            if (src.startsWith(literal, pos)) {
                pos += literal.length();
                return value;
            }
            throw new IllegalArgumentException("JSON 常量无效");
        }

        private Number readNumber() {
            int start = pos;
            if (peek('-')) pos++;
            if (pos >= src.length()) throw new IllegalArgumentException("JSON 数字无效");
            if (peek('0')) {
                pos++;
            } else if (isDigit(src.charAt(pos))) {
                while (pos < src.length() && isDigit(src.charAt(pos))) pos++;
            } else {
                throw new IllegalArgumentException("JSON 数字无效");
            }
            boolean floating = false;
            if (peek('.')) {
                floating = true;
                pos++;
                if (pos >= src.length() || !isDigit(src.charAt(pos))) {
                    throw new IllegalArgumentException("JSON 小数无效");
                }
                while (pos < src.length() && isDigit(src.charAt(pos))) pos++;
            }
            if (peek('e') || peek('E')) {
                floating = true;
                pos++;
                if (peek('+') || peek('-')) pos++;
                if (pos >= src.length() || !isDigit(src.charAt(pos))) {
                    throw new IllegalArgumentException("JSON 指数无效");
                }
                while (pos < src.length() && isDigit(src.charAt(pos))) pos++;
            }
            String token = src.substring(start, pos);
            try {
                if (floating) return Double.parseDouble(token);
                return Long.parseLong(token);
            } catch (NumberFormatException bad) {
                throw new IllegalArgumentException("JSON 数值越界");
            }
        }

        private boolean peek(char c) {
            return pos < src.length() && src.charAt(pos) == c;
        }

        private void expect(char c) {
            if (!peek(c)) throw new IllegalArgumentException("JSON 语法错误");
            pos++;
        }

        private static boolean isDigit(char c) {
            return c >= '0' && c <= '9';
        }
    }
}
