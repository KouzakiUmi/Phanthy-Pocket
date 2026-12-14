package io.github.kouzakiumi.pcldesk;

import com.sun.net.httpserver.HttpServer;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Base64;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/** JDK 17 with org.json before android.jar on the class path. Local loopback only. */
public final class LocalPageTest {
    private static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    private static void reject(String pair) {
        try {
            LocalPage.parse(pair);
            throw new AssertionError("unexpected pairing input accepted");
        } catch (IllegalArgumentException expected) {
            check(expected.getMessage() != null && !expected.getMessage().contains("PCL1-")
                    && !expected.getMessage().contains("PCLO-"));
        }
    }

    private static void invalidResponse(LocalPage page) {
        try {
            page.ready();
            throw new AssertionError("unexpected health response accepted");
        } catch (IOException expected) {
            check(!expected.getMessage().contains(page.password));
        }
    }

    public static void main(String[] args) throws Exception {
        Map<String,Object> control = Map.of("providerID","phanthy_launcher_openai",
                "modelID","Example","variant","high","agent","build");
        Map<String,Object> input = new java.util.HashMap<>(control);
        input.put("prompt","local draft");
        input.put("headers", Map.of("test","private"));
        check(control.equals(WebChoice.clean(input,false)));
        input.put("variant","invalid");
        check(!WebChoice.clean(input,false).containsKey("variant"));
        input.put("modelID","value\nnext");
        check(WebChoice.clean(input,true)==null);
        input.put("modelID","Example");
        input.put("providerID","other");
        check(WebChoice.clean(input,false)==null);
        check(WebChoice.clean(Map.of("auto",true),false)==null);
        check(Map.of("auto",true).equals(WebChoice.clean(Map.of("auto",true),true)));
        System.out.println("PASS WebChoice selection allowlist, fields and provider checks");
        testAssets(args);
        LocalPage page = LocalPage.fresh();
        check(page.codeo);
        check(page.port >= 49152 && page.port <= 65535);
        check(page.password.matches("[0-9a-f]{24}"));
        check(!page.password.equals(LocalPage.fresh().password));
        String pair = "PCLO-" + page.port + "-" + page.password;
        LocalPage parsed = LocalPage.parse(pair);
        check(parsed.port == page.port && page.password.equals(parsed.password));
        check(page.reserveWebOrigin());
        check(parsed.reserveWebOrigin());
        check(!LocalPage.parse("PCLO-" + page.port + "-" + LocalPage.fresh().password).reserveWebOrigin());
        check(parsed.codeo);
        reject(pair.replace("PCLO-", "PCL1-"));
        reject(null);
        reject("");
        reject(" " + pair);
        reject(pair + "\n");
        reject(pair + "x");
        reject(pair.substring(0, pair.length() - 1));
        reject(pair.substring(0, pair.length() - 1) + "A");
        reject("PCLO-65536-" + page.password);
        reject("PCLO-00001-" + page.password);
        reject("PCLO-9999-" + page.password);
        reject(pair.replace("PCLO-", "PCL2-"));
        reject(pair.replace("PCLO-", "PCL0-"));
        reject(pair.replace("PCLO-", "pclo-"));

        String origin = "http://127.0.0.1:" + page.port;
        check(page.sameOrigin(origin + "/"));
        check(page.sameOrigin(origin + "/project%20name?x=1#session"));
        check(!page.sameOrigin(null));
        check(!page.sameOrigin("http://127.0.0.1:80/"));
        check(!page.sameOrigin("http://localhost:" + page.port + "/"));
        check(!page.sameOrigin("http://127.0.0.1.invalid:" + page.port + "/"));
        check(!page.sameOrigin("http://me@127.0.0.1:" + page.port + "/"));
        check(!page.sameOrigin(origin + "/?auth_token=invalid"));
        check(!page.sameOrigin(origin + "/?x=1&auth%5ftoken=invalid"));
        check(!page.sameOrigin(origin + "@example.invalid/"));
        check(!page.sameOrigin(origin + "//example.invalid/"));
        check(!page.sameOrigin(origin.replace("http:", "https:")));
        check(!page.sameOrigin("file:///"));
        check(!page.sameOrigin("content://example"));
        check(!page.sameOrigin("javascript:void(0)"));
        check(!page.sameOrigin(origin + "/%"));

        testEntry(page, origin);

        AtomicInteger hits = new AtomicInteger();
        AtomicInteger status = new AtomicInteger(200);
        String minimal = "{\"healthy\":true,\"version\":\"0.2.20\",\"backend\":\"phanthy-codeo\",\"protocolVersion\":2}";
        AtomicReference<String> response = new AtomicReference<>(minimal);
        String auth = "Basic " + Base64.getEncoder().encodeToString(
                ("phanthy-codeo:" + page.password).getBytes(StandardCharsets.US_ASCII));
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", page.port), 1);
        server.createContext("/", exchange -> {
            try {
                hits.incrementAndGet();
                if (!"GET".equals(exchange.getRequestMethod()) ||
                        !"/global/health".equals(exchange.getRequestURI().toString()) ||
                        !auth.equals(exchange.getRequestHeaders().getFirst("Authorization"))) {
                    exchange.sendResponseHeaders(403, -1);
                    return;
                }
                byte[] body = response.get().getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().add("Content-Type", "application/json");
                if (status.get() == 302) exchange.getResponseHeaders().add("Location", origin + "/redirected");
                exchange.sendResponseHeaders(status.get(), body.length);
                exchange.getResponseBody().write(body);
            } finally {
                exchange.close();
            }
        });
        server.start();
        try {
            check(page.ready());
            response.set("{\"healthy\":true,\"version\":\"1.19.6\"}");
            invalidResponse(page);
            response.set(minimal.replace("true", "false"));
            invalidResponse(page);
            response.set(minimal.replace("0.2.20", "0.2.200"));
            invalidResponse(page);
            response.set("x".repeat(8193));
            invalidResponse(page);
            response.set(minimal);
            status.set(401);
            invalidResponse(page);
            status.set(302);
            invalidResponse(page);
            check(hits.get() == 7);
            status.set(200);
            response.set(minimal.replace("\"backend\"", "\"unknown\""));
            invalidResponse(page);
            String body = "{\"healthy\":true,\"version\":\"0.2.20\",\"backend\":\"phanthy-codeo\"," +
                    "\"protocolVersion\":2,\"capabilities\":{\"permissions\":[\"once\",\"always\",\"reject\"]," +
                    "\"sessionResume\":true,\"turnAbort\":true,\"steering\":true,\"attachments\":true," +
                    "\"reasoning\":true,\"usage\":true,\"models\":true,\"mcp\":true,\"skills\":true," +
                    "\"desktopExpertRuntime\":true,\"nativeSlashCommands\":true,\"questions\":true," +
                    "\"eventRecovery\":\"rest-reconcile\"},\"account\":{\"authenticated\":false}}";
            response.set(body);
            check(page.ready());
            response.set(body.replace("false", "true,\"organizationID\":\"" + "x".repeat(250) + "\""));
            check(page.ready());
            response.set(body.replace("0.2.20", "0.2.21"));
            check(page.ready());
            response.set(body.replace("0.2.20","0.2.22"));
            invalidResponse(page);
            response.set(body.replace("phanthy-codeo", "other"));
            invalidResponse(page);
            response.set(body.replace("Version\":2", "Version\":3"));
            invalidResponse(page);
            String reordered = "{\"backend\":\"phanthy-codeo\",\"protocolVersion\":2,\"version\":\"0.2.20\",\"healthy\":true}";
            response.set(reordered);
            check(page.ready());
            response.set(reordered.replace("true", "\"true\""));
            invalidResponse(page);
            response.set(reordered + "{}");
            invalidResponse(page);
            response.set("not JSON");
            invalidResponse(page);
            check(hits.get() == 18);
        } finally {
            server.stop(0);
        }
        check(!page.ready());
        System.out.println("PASS PCLO only / local assets + SPA / session links / history / API / port reuse / origin / Basic / health / redirects / stopped service");
    }

    private static void testEntry(LocalPage page, String origin) {
        String id = "ses_Abc-123_test";
        String home = origin + "/";
        String route = page.entry("/home/文档🚀 #?", id);
        check(route.equals(home + "L2hvbWUv5paH5qGj8J-agCAjPw/session/" + id));
        check(page.entry("/root", id).equals(home + "L3Jvb3Q/session/" + id));
        check(page.entry("/", id).equals(home + "Lw/session/" + id));
        check(!route.contains(page.password));
        check(home.equals(page.entry(null, null)));
        check(home.equals(page.entry("/root", null)));
        check(home.equals(page.entry(null, id)));
        for (String dir : new String[]{"", "root", "https://example.invalid", "//evil.invalid",
                "/root\n", "/tmp\0", "/" + "a".repeat(4096)}) {
            check(home.equals(page.entry(dir, id)));
        }
        for (String invalid : new String[]{"", "ses_", "id", "ses_../global/health", "ses_#",
                "ses_?auth_token=invalid", "ses_%2F", "ses_\n", "ses_" + "a".repeat(129)}) {
            check(home.equals(page.entry("/root", invalid)));
        }
        check(page.uiHistory(route));
        check(page.uiHistory(home));
        check(!page.uiHistory(null));
        check(!page.uiHistory("about:blank"));
        check(!page.uiHistory("https://example.invalid/"));
        check(!page.uiHistory(home + "global/health"));
        check(!page.uiHistory(home + "global/health?x=1#top"));
        check(!page.uiHistory(home + "global/%68ealth"));
    }

    private static void testAssets(String[] args) throws IOException {
        String index = "index.html\nsite.webmanifest\nassets/main.js\nassets/main.css\n";
        OfficialAssets ui = new OfficialAssets(new ByteArrayInputStream(index.getBytes(StandardCharsets.UTF_8)));
        check(OfficialAssets.INDEX.equals(ui.route("GET", "/", true)));
        check(OfficialAssets.INDEX.equals(ui.route("GET", "/L3Jvb3Q/session/123", true)));
        check("assets/main.js".equals(ui.route("GET", "/assets/main.js", false)));
        check("assets/main.css".equals(ui.route("HEAD", "/assets/main.css", false)));
        check("site.webmanifest".equals(ui.route("GET", "/site.webmanifest", false)));
        check(OfficialAssets.DENY.equals(ui.route("GET", "/assets/missing.js", false)));
        check(OfficialAssets.DENY.equals(ui.route("GET", "/assets/../index.html", true)));
        check(OfficialAssets.DENY.equals(ui.route("GET", "/assets/%2e%2e/other", false)));
        check(OfficialAssets.DENY.equals(ui.route("GET", "/unknown", false)));
        check(ui.route("GET", "/global/health", true) == null);
        check(ui.route("GET", "/global/event", false) == null);
        check(ui.route("GET", "/session", false) == null);
        check(ui.route("GET", "/api/health", false) == null);
        check(ui.route("POST", "/session/123/prompt_async", false) == null);
        check(ui.route("DELETE", "/session/123", false) == null);
        check("text/javascript".equals(OfficialAssets.mime("assets/main.js")));
        check("font/woff2".equals(OfficialAssets.mime("assets/font.woff2")));
        check("text/html".equals(OfficialAssets.mime("index.html")));
        if (args.length != 0) {
            Path manifest = Path.of(args[0]);
            byte[] names;
            if (args[0].endsWith(".apk")) {
                try (java.util.zip.ZipFile apk = new java.util.zip.ZipFile(manifest.toFile())) {
                    names = apk.getInputStream(apk.getEntry("assets/web-index.txt")).readAllBytes();
                }
            } else {
                names = Files.readAllBytes(manifest);
            }
            OfficialAssets actual = new OfficialAssets(new ByteArrayInputStream(names));
            int files = 0;
            for (String name : new String(names, StandardCharsets.UTF_8).lines().toList()) {
                if (name.isBlank()) continue;
                check(name.equals(actual.route("GET", "/" + name, false)));
                check(name.equals("_headers") || !"application/octet-stream".equals(OfficialAssets.mime(name)));
                files++;
            }
            check(files == 952);
            System.out.println("PASS 952 official UI names and MIME types");
        }
    }
}
