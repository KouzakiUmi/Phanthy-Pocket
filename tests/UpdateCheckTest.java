package io.github.kouzakiumi.pcldesk;

public final class UpdateCheckTest {
    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static void checkThrows(Runnable action, String message) {
        try {
            action.run();
        } catch (IllegalArgumentException expected) {
            return;
        }
        throw new AssertionError(message);
    }

    public static void main(String[] args) {
        verifySemver();
        verifyUrls();
        verifySumsAndDigests();
        verifyReleaseJson();
        System.out.println("PASS UpdateCheckTest");
    }

    private static void verifySemver() {
        check(UpdateCheck.parseSemver("0.1.13") != null, "plain semver");
        check(UpdateCheck.parseSemver("v1.2.3") != null, "v-prefixed semver");
        check(UpdateCheck.parseSemver("01.2.3") == null, "leading zero rejected");
        check(UpdateCheck.parseSemver("1.2") == null, "short semver rejected");
        check(UpdateCheck.parseSemver("1.2.3-beta") == null, "prerelease rejected");
        check(UpdateCheck.parseSemver("1.2.3+14") == null, "build metadata rejected");

        check(UpdateCheck.isNewer("0.1.14", 15, "0.1.13", 14), "patch bump");
        check(UpdateCheck.isNewer("0.2.0", 15, "0.1.99", 14), "minor bump");
        check(UpdateCheck.isNewer("1.0.0", 15, "0.9.9", 14), "major bump");
        check(UpdateCheck.isNewer("0.1.13", 15, "0.1.13", 14), "same semver higher code");
        check(!UpdateCheck.isNewer("0.1.13", 14, "0.1.13", 14), "equal version");
        check(!UpdateCheck.isNewer("0.1.12", 99, "0.1.13", 14), "semver downgrade rejected");
        check(UpdateCheck.isNewer("0.1.14", 15, "dev", 14), "dev falls back to code");
        check(!UpdateCheck.isNewer("0.1.14", 10, "dev", 14), "dev rejects lower code");
    }

    private static void verifyUrls() {
        check(UpdateCheck.isAllowedMetadataUrl(UpdateCheck.API_URL), "api url");
        check(!UpdateCheck.isAllowedMetadataUrl("http://api.github.com/repos/" + UpdateCheck.REPO + "/releases/latest"), "http metadata rejected");
        check(!UpdateCheck.isAllowedMetadataUrl("https://api.github.com/repos/other/repo/releases/latest"), "other repo rejected");
        check(!UpdateCheck.isAllowedMetadataUrl("https://user@api.github.com/repos/" + UpdateCheck.REPO + "/releases/latest"), "userinfo rejected");
        check(!UpdateCheck.isAllowedMetadataUrl(UpdateCheck.API_URL + "?x=1"), "query rejected");

        check(UpdateCheck.isAllowedDownloadUrl("https://github.com/" + UpdateCheck.REPO + "/releases/download/v0.1.14/Phanthy-Pocket-0.1.14-arm64.apk"), "github download");
        check(UpdateCheck.isAllowedDownloadUrl("https://objects.githubusercontent.com/github-production-release-asset-123/asset?token=abc"), "objects githubusercontent");
        check(UpdateCheck.isAllowedDownloadUrl("https://release-assets.githubusercontent.com/123/apk?sig=xyz"), "release-assets githubusercontent");
        check(!UpdateCheck.isAllowedDownloadUrl("http://objects.githubusercontent.com/a/b"), "http download rejected");
        check(!UpdateCheck.isAllowedDownloadUrl("https://githubusercontent.com/a/b"), "bare githubusercontent rejected");
        check(!UpdateCheck.isAllowedDownloadUrl("https://evilgithubusercontent.com/a/b"), "suffix spoof rejected");
        check(!UpdateCheck.isAllowedDownloadUrl("https://github.com/other/repo/releases/download/v1/a.apk"), "other repo download rejected");
        check(!UpdateCheck.isAllowedDownloadUrl("https://objects.githubusercontent.com/a/b\n"), "control char rejected");
        check(!UpdateCheck.isAllowedDownloadUrl("https://user:pw@objects.githubusercontent.com/a/b"), "download userinfo rejected");

        check(UpdateCheck.isAllowedReleasePageUrl(UpdateCheck.RELEASES_PAGE), "release page latest");
        check(UpdateCheck.isAllowedReleasePageUrl("https://github.com/" + UpdateCheck.REPO + "/releases/tag/v0.1.14"), "release tag page");
        check(!UpdateCheck.isAllowedReleasePageUrl("https://evil.example/" + UpdateCheck.REPO + "/releases"), "spoofed page rejected");
    }

    private static void verifySumsAndDigests() {
        String h1 = "a".repeat(64);
        String h2 = "b".repeat(64);
        check(h1.equals(UpdateCheck.normalizeDigest("SHA256:" + h1.toUpperCase())), "prefixed digest normalized");
        check(UpdateCheck.normalizeDigest("sha256:bad") == null, "bad digest rejected");

        String sums = h1 + "  Phanthy-Pocket-0.1.14-arm64.apk\n"
                + h2 + "  pcl-share.sh\n";
        check(h1.equals(UpdateCheck.parseSha256Sums(sums, "Phanthy-Pocket-0.1.14-arm64.apk")), "exact sum match");
        check(UpdateCheck.parseSha256Sums(sums, "missing.apk") == null, "missing sum null");
        String dupConflict = h1 + "  Phanthy-Pocket-0.1.14-arm64.apk\n"
                + h2 + "  Phanthy-Pocket-0.1.14-arm64.apk\n";
        check(UpdateCheck.parseSha256Sums(dupConflict, "Phanthy-Pocket-0.1.14-arm64.apk") == null, "conflicting duplicate rejected");

        check(h1.equals(UpdateCheck.resolveExpectedSha256("sha256:" + h1, h1)), "matching digests accepted");
        check(h1.equals(UpdateCheck.resolveExpectedSha256(null, h1)), "sums fallback accepted");
        check(h1.equals(UpdateCheck.resolveExpectedSha256("sha256:" + h1, null)), "asset digest accepted");
        check(UpdateCheck.resolveExpectedSha256(null, null) == null, "both null stays null");
        checkThrows(() -> UpdateCheck.resolveExpectedSha256("sha256:" + h1, h2), "mismatch throws");
        checkThrows(() -> UpdateCheck.resolveExpectedSha256("invalid", h1), "malformed throws");
    }

    private static String sampleJson(String digest, String extraFlags) {
        return "{"
                + "\"tag_name\":\"v0.1.14\","
                + "\"draft\":false,"
                + "\"prerelease\":false,"
                + extraFlags
                + "\"published_at\":\"2026-12-29T08:00:00Z\","
                + "\"html_url\":\"https://github.com/KouzakiUmi/Phanthy-Pocket/releases/tag/v0.1.14\","
                + "\"body\":\"Android 10+ · ARM64 · 版本代码 15\\r\\n\\r\\n### 更新内容\\n- 优化体验\\n<!-- phanthy-pocket:android-release -->\","
                + "\"assets\":["
                + "  {\"name\":\"Phanthy-Pocket-0.1.14-arm64.apk\",\"state\":\"uploaded\",\"size\":26214400,"
                + "   \"digest\":" + (digest == null ? "null" : "\"" + digest + "\"") + ","
                + "   \"browser_download_url\":\"https://github.com/KouzakiUmi/Phanthy-Pocket/releases/download/v0.1.14/Phanthy-Pocket-0.1.14-arm64.apk\"},"
                + "  {\"name\":\"SHA256SUMS.txt\",\"state\":\"uploaded\",\"size\":320,"
                + "   \"browser_download_url\":\"https://github.com/KouzakiUmi/Phanthy-Pocket/releases/download/v0.1.14/SHA256SUMS.txt\"}"
                + "]"
                + "}";
    }

    private static void verifyReleaseJson() {
        String h1 = "0123456789abcdef".repeat(4);
        String h2 = "fedcba9876543210".repeat(4);
        String sums = h1 + "  Phanthy-Pocket-0.1.14-arm64.apk\n";

        UpdateCheck.ReleaseInfo info = UpdateCheck.parseReleaseJson(
                sampleJson("sha256:" + h1, ""), "0.1.13", 14, sums);
        check(info.hasUpdate, "hasUpdate");
        check("0.1.14".equals(info.version), "version");
        check("v0.1.14".equals(info.tag), "tag");
        check(info.versionCode == 15, "versionCode");
        check(info.apkSize == 26214400L, "apkSize");
        check(h1.equals(info.sha256), "sha256");
        check(info.sumsUrl != null, "sumsUrl");
        check(!info.notes.contains("phanthy-pocket:android-release"), "owner mark stripped");
        check(!info.notes.contains("\r"), "CR stripped");

        UpdateCheck.ReleaseInfo noDigest = UpdateCheck.parseReleaseJson(
                sampleJson(null, ""), "0.1.13", 14, null);
        check(noDigest.sha256 == null, "null before sums merge");
        UpdateCheck.ReleaseInfo merged = UpdateCheck.withSumsText(noDigest, sums);
        check(h1.equals(merged.sha256), "sums merged");

        checkThrows(() -> UpdateCheck.parseReleaseJson(
                sampleJson("sha256:" + h1, ""), "0.1.13", 14, h2 + "  Phanthy-Pocket-0.1.14-arm64.apk\n"),
                "digest vs sums mismatch throws");
        checkThrows(() -> UpdateCheck.parseReleaseJson(
                "{\"tag_name\":\"v0.1.14\",\"draft\":true,\"prerelease\":false,\"assets\":[]}", "0.1.13", 14, null),
                "draft rejected");
        checkThrows(() -> UpdateCheck.parseReleaseJson(
                "{\"tag_name\":\"v0.1.14\",\"draft\":false,\"prerelease\":true,\"assets\":[]}", "0.1.13", 14, null),
                "prerelease rejected");
        checkThrows(() -> UpdateCheck.parseReleaseJson(
                "{\"tag_name\":\"v0.1.14\",\"draft\":false,\"prerelease\":false,\"assets\":[]}", "0.1.13", 14, null),
                "missing apk rejected");
        checkThrows(() -> UpdateCheck.parseReleaseJson(
                sampleJson("sha256:" + h1, "").replace("https://github.com/KouzakiUmi/Phanthy-Pocket/releases/download/", "https://evil.example/"),
                "0.1.13", 14, null),
                "untrusted apk url rejected");
    }
}
