package io.github.kouzakiumi.pcldesk;

import android.content.Context;
import android.content.res.AssetManager;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.system.Os;
import java.io.*;
import java.net.InetAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.*;
import java.util.function.Consumer;
import java.util.zip.GZIPInputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/** Single owner for the app's private Linux image. Call install on a worker thread. */
public final class Guest {
    private Guest() {}
    private static final String[] ARCHIVES = {"runtime.tar.gz", "agents.tar.gz", "codeo.tar.gz"};
    private static final String[] LABELS = {"正在安装 Ubuntu 和 Node.js", "正在安装官方 PCL",
            "正在安装 Bun 和 Phanthy Code"};
    private static final String CODEO_BIN = "opt/pcl/codeo/node_modules/.bin";
    private static final String[] PROGRAMS = {
        "usr/bin/env", "usr/bin/bash", "opt/node/bin/node", "opt/node/bin/npm",
        "opt/pcl/node_modules/.bin/pcl", CODEO_BIN + "/bun", CODEO_BIN + "/phanthy-codeo"
    };
    private static final String BIN = "/opt/pcl/node_modules/.bin:/opt/node/bin";
    private static final String SYSTEM = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";

    private static File runtime(Context c) { return new File(c.getFilesDir(), "runtime"); }
    private static File root(Context c) { return new File(runtime(c), "rootfs"); }
    private static File home(Context c) { return new File(runtime(c), "home"); }
    public static File workspace(Context c) { return new File(home(c), "workspace"); }

    // App-only updates should not reinstall the guest. The signed APK's central directory
    // identifies the embedded archives without reading hundreds of MB at each startup.
    // The app requires its original launcher and bundled Phanthy Code runtime.
    static final class Image {
        // Both 0.1.12 builds have the same PCL archive and identical loadable
        // Node segments. The earlier image has newer Ubuntu CA and Brotli
        // packages. Reuse that guest in place, including user-installed tools.
        private static final String PUBLIC_BASE = ".pcl-guest-1-127847776-1494404212-453673-3630509186";
        private static final String EARLIER_BASE = ".pcl-guest-1-126990436-521491172-453673-3630509186";
        final String stamp;
        final String base;
        private final String codeo;
        private final String[] acceptedBases;

        private static ZipEntry[] metadata(String source) throws IOException {
            ZipEntry[] entries = new ZipEntry[ARCHIVES.length];
            try (ZipFile apk = new ZipFile(source)) {
                for (int i = 0; i < entries.length; i++) entries[i] = apk.getEntry("assets/" + ARCHIVES[i]);
            }
            return entries;
        }
        Image(String source) throws IOException { this(metadata(source)); }
        Image(ZipEntry[] entries) throws IOException {
            if (entries.length != ARCHIVES.length) throw new IOException("运行资源数量不符");
            String[] parts = new String[entries.length];
            for (int i = 0; i < entries.length; i++) {
                ZipEntry e = entries[i];
                if (e == null || e.getSize() <= 0 || e.getCrc() < 0)
                    throw new IOException("缺少运行资源 " + ARCHIVES[i]);
                parts[i] = "-" + e.getSize() + "-" + e.getCrc();
            }
            base = ".pcl-guest-1" + parts[0] + parts[1];
            codeo = parts[2];
            stamp = base + codeo;
            acceptedBases = PUBLIC_BASE.equals(base)
                    ? new String[]{base, EARLIER_BASE} : new String[]{base};
        }

        private static boolean marker(Path path) {
            try {
                BasicFileAttributes a = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                return a.isRegularFile() && a.size() == 0;
            } catch (IOException ignored) {
                return false;
            }
        }
        boolean installed(File live) {
            if (!Files.isDirectory(live.toPath(), LinkOption.NOFOLLOW_LINKS)) return false;
            for (String prefix : acceptedBases) {
                if (marker(live.toPath().resolve(prefix + codeo))) return true;
            }
            return false;
        }
        // Only scan on a Codeo change. Ignore unrelated images, links and user files.
        List<Path> toolMarkers(File live) throws IOException {
            List<Path> found = new ArrayList<>();
            if (!Files.isDirectory(live.toPath(), LinkOption.NOFOLLOW_LINKS)) return found;
            for (String prefix : acceptedBases) {
                try (DirectoryStream<Path> names = Files.newDirectoryStream(live.toPath(), prefix + "-*")) {
                    for (Path old : names) {
                        String suffix = old.getFileName().toString().substring(prefix.length());
                        if (suffix.matches("-[1-9][0-9]*-[0-9]+") && marker(old)) found.add(old);
                    }
                }
            }
            return found;
        }
        boolean matchesTools(File live) throws IOException { return !toolMarkers(live).isEmpty(); }
        int count() { return ARCHIVES.length; }
        String path() { return BIN + ":/" + CODEO_BIN + ":" + SYSTEM; }
    }

    public static boolean hasCodeo(Context c) {
        try {
            new Image(c.getApplicationInfo().sourceDir);
            return true;
        } catch (IOException error) {
            return false;
        }
    }

    private static boolean complete(File root) {
        for (String program : PROGRAMS) if (!new File(root, program).isFile()) return false;
        return new File(root, "opt/node/lib/libatomic.so.1").isFile()
                && new File(root, "etc/ssl/certs/ca-certificates.crt").isFile();
    }

    static boolean ready(File root, File workspace, Image image) {
        return image.installed(root) && Files.isDirectory(workspace.toPath(), LinkOption.NOFOLLOW_LINKS)
                && complete(root);
    }

    private static boolean ready(Context c, Image image) {
        return ready(root(c), workspace(c), image);
    }

    static final class EnvironmentIssue extends IOException {
        private EnvironmentIssue(String message) { super(message); }
    }

    public static boolean ready(Context c) {
        try {
            return ready(c, new Image(c.getApplicationInfo().sourceDir));
        } catch (IOException e) {
            return false;
        }
    }

    private static void dir(File file) throws IOException {
        if ((!file.isDirectory() && !file.mkdirs()) || Files.isSymbolicLink(file.toPath()))
            throw new IOException("无法准备目录 " + file.getName());
    }

    // Only replaceable images are ever removed. The separately bound home has no ancestor
    // inside them. walkFileTree does not follow a symlink, including at its starting path.
    private static void discard(File file) throws IOException {
        if (!Files.exists(file.toPath(), LinkOption.NOFOLLOW_LINKS)) return;
        Files.walkFileTree(file.toPath(), new SimpleFileVisitor<Path>() {
            @Override public FileVisitResult visitFile(Path item, BasicFileAttributes attrs) throws IOException {
                Files.delete(item);
                return FileVisitResult.CONTINUE;
            }
            @Override public FileVisitResult postVisitDirectory(Path item, IOException error) throws IOException {
                if (error != null) throw error;
                Files.delete(item);
                return FileVisitResult.CONTINUE;
            }
        });
    }

    // A Codeo-only release must not replace Ubuntu, PCL, locally installed
    // packages or the bound home directory. Keep the previous tree until the
    // new tree has been verified and its completion marker published.
    private static Path checkedFolder(Path parent, String name) throws IOException {
        Path p=parent.resolve(name);
        if(!Files.isDirectory(p,LinkOption.NOFOLLOW_LINKS)) throw new IOException("运行目录不完整，请检查 "+name);
        return p;
    }
    private static Path codeoPath(File root) throws IOException {
        Path path=root.toPath();
        if(!Files.isDirectory(path,LinkOption.NOFOLLOW_LINKS)) throw new IOException("运行目录无效");
        return checkedFolder(checkedFolder(path,"opt"),"pcl").resolve("codeo");
    }
    private static boolean present(Path p) {return Files.exists(p,LinkOption.NOFOLLOW_LINKS);}
    private static void move(Path from,Path to) throws IOException {
        if(present(to))throw new IOException("目标目录已存在");
        Files.move(from,to,StandardCopyOption.ATOMIC_MOVE);
    }
    static void recoverCodeo(File live, Image image) throws IOException {
        Path backup=live.toPath().resolveSibling("previous-codeo");
        if(!present(backup))return;
        Path dest=codeoPath(live);
        if(!Files.isDirectory(backup,LinkOption.NOFOLLOW_LINKS))throw new IOException("旧组件目录无效");
        if(present(dest) && complete(live) && image.installed(live)){
            discard(backup.toFile());
            return;
        }
        if(present(dest)) {
            if(!Files.isDirectory(dest,LinkOption.NOFOLLOW_LINKS))throw new IOException("组件路径无效");
            Path rejected=live.toPath().resolveSibling("interrupted-codeo");
            discard(rejected.toFile());
            move(dest,rejected);
        }
        move(backup,dest);
        discard(live.toPath().resolveSibling("interrupted-codeo").toFile());
    }
    static void switchCodeo(File live,File staged,Image image) throws IOException {
        Path dest=codeoPath(live),fresh=codeoPath(staged);
        Path backup=live.toPath().resolveSibling("previous-codeo");
        if(!Files.isDirectory(dest,LinkOption.NOFOLLOW_LINKS)||!Files.isDirectory(fresh,LinkOption.NOFOLLOW_LINKS))
            throw new IOException("Codeo 运行目录无效");
        for(String name:new String[]{"bun","phanthy-codeo"})
            if(!fresh.resolve("node_modules/.bin/"+name).toFile().isFile())throw new IOException("缺少原版运行组件");
        move(dest,backup);
        try {
            move(fresh,dest);
            if(!complete(live)) throw new IOException("更新后运行环境不完整");
            Files.createFile(live.toPath().resolve(image.stamp));
        } catch(IOException failure) {
            if(present(dest))move(dest,fresh);
            move(backup,dest);
            throw failure;
        }
        for (Path previous : image.toolMarkers(live)) {
            if (!previous.getFileName().toString().equals(image.stamp)) Files.delete(previous);
        }
        discard(backup.toFile());
    }

    public static synchronized void install(Context c, Consumer<String> progress) throws Exception {
        if (progress == null) progress = ignored -> {};
        File nativeDir = new File(c.getApplicationInfo().nativeLibraryDir);
        for (String lib : new String[]{"libproot.so", "libproot-loader.so", "libandroid-shmem.so", "libtalloc.so"}) {
            if (!new File(nativeDir, lib).isFile()) throw new IOException("未找到 ARM64 运行库 " + lib);
        }
        dir(runtime(c));
        dir(home(c));
        dir(workspace(c));
        dir(new File(home(c), ".l2s"));
        File live = root(c), next = new File(runtime(c), "installing"), old = new File(runtime(c), "previous");
        if (!live.exists() && old.isDirectory()) Os.rename(old.getPath(), live.getPath());
        discard(next);
        discard(old);
        Image image = new Image(c.getApplicationInfo().sourceDir);
        recoverCodeo(live,image);
        if (!ready(c,image) && image.matchesTools(live)) {
            if(!complete(live)) throw new EnvironmentIssue("现有 Linux 环境缺少运行组件，已保留原目录。请勿清除应用数据。");
            dir(next);
            progress.accept("仅更新官方 Phanthy Code，保留现有 Linux 环境…");
            try (InputStream raw=c.getAssets().open("codeo.tar.gz",AssetManager.ACCESS_STREAMING)) {
                GuestArchive.unpack(next,raw,"codeo.tar.gz","正在更新 Phanthy Code",progress);
            }
            switchCodeo(live,next,image);
            discard(next);
        } else if (!ready(c, image)) {
            if(live.exists()) throw new EnvironmentIssue("当前版本无法复用已有的 Linux 环境。已保留项目和工具，请勿清除应用数据。");
            dir(next);
            for (int i = 0; i < image.count(); i++) {
                String part = LABELS[i];
                progress.accept(part);
                try (InputStream raw = c.getAssets().open(ARCHIVES[i], AssetManager.ACCESS_STREAMING)) {
                    GuestArchive.unpack(next, raw, ARCHIVES[i], part, progress);
                }
            }
            if (!complete(next)) throw new IOException("Linux 运行环境缺少必要文件");
            Files.createFile(new File(next, image.stamp).toPath());
            if (live.exists()) Os.rename(live.getPath(), old.getPath());
            try {
                Os.rename(next.getPath(), live.getPath());
            } catch (Exception failure) {
                if (old.exists() && !live.exists()) Os.rename(old.getPath(), live.getPath());
                throw failure;
            }
            discard(old);
        }
        refreshDns(c);
    }

    // No fixed public resolver. Preserve the last usable file across a brief network change.
    private static synchronized void refreshDns(Context c) throws Exception {
        ConnectivityManager cm = c.getSystemService(ConnectivityManager.class);
        Network current = cm == null ? null : cm.getActiveNetwork();
        LinkProperties lp = current == null ? null : cm.getLinkProperties(current);
        if (lp == null) return;
        Set<String> servers = new LinkedHashSet<>();
        for (InetAddress address : lp.getDnsServers()) {
            if (address.isLinkLocalAddress() || address.isAnyLocalAddress()) continue;
            String ip = address.getHostAddress();
            if (ip != null && ip.indexOf('%') < 0) servers.add(ip);
            if (servers.size() == 3) break;
        }
        if (servers.isEmpty()) return;
        StringBuilder config = new StringBuilder();
        for (String server : servers) config.append("nameserver ").append(server).append('\n');
        config.append("options timeout:2 attempts:2 single-request\n");
        File etc = new File(root(c), "etc");
        if (Files.isSymbolicLink(etc.toPath())) throw new IOException("运行环境的 etc 目录异常");
        File temp = File.createTempFile("dns-", ".tmp", etc);
        try {
            Files.write(temp.toPath(), config.toString().getBytes(StandardCharsets.US_ASCII));
            Os.rename(temp.getPath(), new File(etc, "resolv.conf").getPath());
        } finally {
            Files.deleteIfExists(temp.toPath());
        }
    }

    public static ProcessBuilder command(Context c, String... argv) {
        if (argv.length == 0 || argv[0].isEmpty()) throw new IllegalArgumentException("缺少程序名");
        Image image;
        try {
            image = new Image(c.getApplicationInfo().sourceDir);
        } catch (IOException error) {
            throw new IllegalStateException("无法读取已安装的运行资源", error);
        }
        if (!ready(c, image)) throw new IllegalStateException("请先完成运行环境安装");
        File temp = new File(c.getCacheDir(), "proot-tmp");
        try {
            dir(temp);
            refreshDns(c);
        } catch (Exception e) {
            throw new IllegalStateException("无法准备本地网络或临时目录", e);
        }
        String lib = c.getApplicationInfo().nativeLibraryDir;
        String fs = root(c).getAbsolutePath();
        List<String> args = new ArrayList<>(Arrays.asList(
                lib + "/libproot.so", "--kill-on-exit", "--link2symlink", "--sysvipc", "-L", "-0",
                "--rootfs=" + fs, "--cwd=/root/workspace",
                "-b", "/dev", "-b", "/dev/urandom:/dev/random", "-b", "/proc",
                "-b", "/proc/self/fd:/dev/fd", "-b", "/proc/self/fd/0:/dev/stdin",
                "-b", "/proc/self/fd/1:/dev/stdout", "-b", "/proc/self/fd/2:/dev/stderr",
                "-b", "/sys", "-b", fs + "/var/lib/pcl/empty:/sys/fs/selinux",
                "-b", fs + "/var/lib/pcl/shm:/dev/shm", "-b", "/system",
                "-b", home(c).getAbsolutePath() + ":/root"));
        if (new File("/apex").isDirectory()) Collections.addAll(args, "-b", "/apex");
        Collections.addAll(args, "/usr/bin/env", "-i",
                "HOME=/root", "USER=root", "LOGNAME=root", "SHELL=/bin/bash", "PATH=" + image.path(),
                "TERM=xterm-256color", "LANG=C.UTF-8", "TMPDIR=/tmp", "TZ=" + TimeZone.getDefault().getID(),
                "XDG_DATA_DIRS=/usr/local/share:/usr/share:/system",
                "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt", "UV_USE_IO_URING=0",
                "NODE_OPTIONS=--dns-result-order=ipv4first");
        Collections.addAll(args, argv);
        ProcessBuilder pb = new ProcessBuilder(args).directory(c.getFilesDir());
        Map<String, String> env = pb.environment();
        env.clear();
        env.put("PATH", "/system/bin:/system/xbin");
        env.put("ANDROID_ROOT", "/system");
        env.put("ANDROID_DATA", "/data");
        env.put("HOME", c.getFilesDir().getAbsolutePath());
        env.put("TMPDIR", temp.getAbsolutePath());
        env.put("PROOT_TMP_DIR", temp.getAbsolutePath());
        env.put("PROOT_LOADER", lib + "/libproot-loader.so");
        env.put("PROOT_L2S_DIR", new File(home(c), ".l2s").getAbsolutePath());
        env.put("LD_LIBRARY_PATH", lib);
        return pb;
    }
}

/** Streaming reader for the build-generated GNU/ustar archives. Null root is PC validation mode. */
final class GuestArchive {
    private static final int BLOCK = 512;
    private static final int BUFFER = 128 * 1024;
    private static String text(byte[] b, int start, int len) {
        int end = start;
        while (end < start + len && b[end] != 0) end++;
        return new String(b, start, end - start, StandardCharsets.UTF_8);
    }
    private static long octal(byte[] hdr, int start, int n) throws IOException {
        try {
            return Long.parseLong(text(hdr, start, n).trim(), 8);
        } catch (NumberFormatException bad) {
            throw new IOException("归档数值格式错误", bad);
        }
    }
    private static void padding(DataInputStream in, long size, byte[] buffer) throws IOException {
        in.readFully(buffer, 0, (int)((BLOCK - size % BLOCK) % BLOCK));
    }
    private static String path(String name, boolean directory, String prefix) throws IOException {
        while (name.startsWith("./")) name = name.substring(2);
        while (name.endsWith("/")) name = name.substring(0, name.length() - 1);
        if (name.isEmpty() || name.startsWith("/") || name.contains("\\") || name.indexOf('\0') >= 0
                || name.contains("//") || ("/" + name + "/").contains("/../") || ("/" + name + "/").contains("/./"))
            throw new IOException("归档路径无效 " + name);
        if (!prefix.isEmpty() && !name.startsWith(prefix + "/")
                && !(directory && (name.equals(prefix) || prefix.startsWith(name + "/"))))
            throw new IOException("工具目录越界 " + name);
        return name;
    }
    private static void checkLink(String name, String link, int minDepth) throws IOException {
        if (link.isEmpty() || link.startsWith("/") || link.contains("\\"))
            throw new IOException("软链接无效 " + name);
        int depth = name.split("/").length - 1;
        for (String part : link.split("/")) {
            if ("..".equals(part)) depth--;
            else if (!part.isEmpty() && !".".equals(part)) depth++;
            if (depth < minDepth) throw new IOException("软链接越界 " + name);
        }
    }

    static int unpack(File root, InputStream raw, String archive, String label, Consumer<String> progress) throws Exception {
        String prefix = "codeo.tar.gz".equals(archive) ? "opt/pcl/codeo" :
                "agents.tar.gz".equals(archive) ? "opt/pcl" : "";
        int minDepth = prefix.isEmpty() ? 0 : prefix.split("/").length;
        byte[] h = new byte[BLOCK], scratch = new byte[BUFFER];
        Map<String, String> links = new LinkedHashMap<>();
        int entries = 0;
        long written = 0, nextReport = 16L << 20;
        String longName = null, longLink = null;
        try (DataInputStream in = new DataInputStream(new BufferedInputStream(new GZIPInputStream(raw, BUFFER), BUFFER))) {
            while (true) {
                in.readFully(h);
                long checksum = 0;
                for (byte b : h) checksum += b & 255;
                if (checksum == 0) {
                    // Consume through gzip EOF to check CRC and reject concatenated payloads.
                    long trailing = 0;
                    for (int n; (n = in.read(scratch)) != -1; ) {
                        for (int k = 0; k < n; k++) if (scratch[k] != 0) throw new IOException("归档尾部异常");
                        trailing += n;
                    }
                    if (trailing < BLOCK || longName != null || longLink != null) throw new IOException("归档不完整");
                    break;
                }
                for (int i = 148; i < 156; i++) checksum += 32 - (h[i] & 255);
                if (checksum != octal(h, 148, 8)) throw new IOException("归档校验错误");
                int type = h[156] & 255;
                long size = octal(h, 124, 12);
                if (size < 0 || size > (1L << 30)) throw new IOException("归档文件过大");
                if (type == 'L' || type == 'K') {
                    if (size > 8192) throw new IOException("归档路径过长");
                    in.readFully(scratch, 0, (int)size);
                    String value = text(scratch, 0, (int)size);
                    if (type == 'L') longName = value; else longLink = value;
                    padding(in, size, scratch);
                    continue;
                }
                String name = longName != null ? longName : text(h, 0, 100);
                if (longName == null && h[262] == 0 && h[345] != 0)
                    name = text(h, 345, 155) + "/" + name;
                String link = longLink != null ? longLink : text(h, 157, 100);
                longName = longLink = null;
                name = path(name, type == '5', prefix);
                if ((name.equals("opt/pcl/codeo") || name.startsWith("opt/pcl/codeo/"))
                        && !"codeo.tar.gz".equals(archive)) throw new IOException("工具目录重复 " + name);
                int mode = (int)octal(h, 100, 8);
                File out = root == null ? null : new File(root, name);
                entries++;
                if (type == '0' || type == 0) {
                    if (out != null) Files.createDirectories(out.getParentFile().toPath());
                    try (OutputStream to = out == null ? null : Files.newOutputStream(out.toPath(), StandardOpenOption.CREATE_NEW)) {
                        long left = size;
                        while (left > 0) {
                            int n = (int)Math.min(left, scratch.length);
                            in.readFully(scratch, 0, n);
                            if (to != null) to.write(scratch, 0, n);
                            left -= n;
                            written += n;
                            if (written >= nextReport) {
                                progress.accept(label + " · " + (written >> 20) + " MiB");
                                nextReport = written + (16L << 20);
                            }
                        }
                    }
                    if (out != null) Os.chmod(out.getPath(), (mode & 0777) | 0600);
                    padding(in, size, scratch);
                } else if (size != 0) {
                    throw new IOException("目录或链接带有内容 " + name);
                } else if (type == '5') {
                    if (out != null) {
                        Files.createDirectories(out.toPath());
                        Os.chmod(out.getPath(), (mode & 01777) | 0700);
                    }
                } else if (type == '2') {
                    checkLink(name, link, minDepth);
                    if (links.put(name, link) != null) throw new IOException("重复软链接 " + name);
                } else {
                    throw new IOException("不支持的归档条目 " + name);
                }
            }
        }
        // Install links last. No archive member may be written through an earlier link.
        if (root != null) {
            for (String name : links.keySet()) Files.createDirectories(new File(root, name).getParentFile().toPath());
            for (Map.Entry<String, String> link : links.entrySet())
                Os.symlink(link.getValue(), new File(root, link.getKey()).getPath());
        }
        return entries;
    }
}
