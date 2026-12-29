package io.github.kouzakiumi.pcldesk;

import java.io.File;
import java.io.IOException;
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.SecureRandom;
import java.util.*;

/** Pure-JVM helpers for launching the guest rootfs under tawcroot and migrating legacy PRoot links. */
final class TawcrootSupport {
    private TawcrootSupport() {}

    static final String LIBRARY = "libtawcroot.so";
    static final int MIN_API = 29;
    private static final String[] DEVICES = {"null", "zero", "full", "urandom", "tty", "ptmx", "pts"};
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final String MIGRATE_PREFIX = ".pcl-migrate-";

    /** Maintains a bindable directory of symlinks matching Android's /dev and /proc/self/fd entries. */
    static void writeDevView(File devViewDir) throws IOException {
        Path dir = devViewDir.toPath();
        if (Files.isSymbolicLink(dir)) {
            throw new IOException("tawcroot dev-view 不能是符号链接");
        }
        Files.createDirectories(dir);
        Map<String, String> links = new LinkedHashMap<>();
        for (String name : DEVICES) {
            if (new File("/dev", name).exists()) {
                links.put(name, "/dev/" + name);
            }
        }
        links.put("random", "/dev/urandom");
        links.put("fd", "/proc/self/fd");
        links.put("stdin", "/proc/self/fd/0");
        links.put("stdout", "/proc/self/fd/1");
        links.put("stderr", "/proc/self/fd/2");
        for (Map.Entry<String, String> entry : links.entrySet()) {
            Path link = dir.resolve(entry.getKey());
            Path expected = Paths.get(entry.getValue());
            Path existing = null;
            try {
                if (Files.isSymbolicLink(link)) existing = Files.readSymbolicLink(link);
            } catch (IOException ignored) {}
            if (expected.equals(existing)) continue;
            Files.deleteIfExists(link);
            Files.createSymbolicLink(link, expected);
        }
    }

    /** Builds the tawcroot invocation matching the guest bind layout and clean environment. */
    static List<String> buildArgs(
            String libDir,
            String rootfs,
            String devView,
            String home,
            boolean hasApex,
            String guestPath,
            String tz,
            String... argv) {
        List<String> args = new ArrayList<>();
        Collections.addAll(args,
                libDir + "/" + LIBRARY, "-s", "-r", rootfs,
                "-b", devView + ":/dev",
                "-b", "/proc:/proc",
                "-b", "/sys:/sys",
                "-b", rootfs + "/var/lib/pcl/empty:/sys/fs/selinux",
                "-b", rootfs + "/var/lib/pcl/shm:/dev/shm",
                "-b", "/system:/system",
                "-b", home + ":/root");
        if (hasApex) Collections.addAll(args, "-b", "/apex:/apex");
        Collections.addAll(args,
                "--", "/usr/bin/env", "-i",
                "HOME=/root", "USER=root", "LOGNAME=root", "SHELL=/bin/bash",
                "PATH=" + guestPath,
                "TERM=xterm-256color", "LANG=C.UTF-8", "TMPDIR=/tmp", "TZ=" + tz,
                "XDG_DATA_DIRS=/usr/local/share:/usr/share:/system",
                "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt",
                "UV_USE_IO_URING=0",
                "NODE_OPTIONS=--dns-result-order=ipv4first");
        Collections.addAll(args, argv);
        return args;
    }

    /**
     * Atomically converts legacy PRoot --link2symlink links referencing <home>/.l2s/.l2s.*
     * into real regular files so tawcroot can read them directly. Safe to re-run if interrupted.
     */
    static int migrateProotLinks(File rootfs, File home) throws IOException {
        Path l2s = home.toPath().toAbsolutePath().normalize().resolve(".l2s");
        if (!Files.isDirectory(l2s, LinkOption.NOFOLLOW_LINKS)) return 0;
        Path realL2s = l2s.toRealPath();
        Map<Path, Path> replacements = new LinkedHashMap<>();
        Set<Path> visitedRoots = new LinkedHashSet<>();
        for (File candidate : new File[]{rootfs, home}) {
            if (candidate == null || !Files.isDirectory(candidate.toPath(), LinkOption.NOFOLLOW_LINKS)) continue;
            Path rootPath = candidate.toPath().toRealPath();
            if (!visitedRoots.add(rootPath)) continue;
            Files.walkFileTree(rootPath, new SimpleFileVisitor<Path>() {
                @Override public FileVisitResult preVisitDirectory(Path dir, BasicFileAttributes attrs) {
                    if (dir.equals(realL2s)) return FileVisitResult.SKIP_SUBTREE;
                    return FileVisitResult.CONTINUE;
                }
                @Override public FileVisitResult visitFileFailed(Path file, IOException exc) {
                    return FileVisitResult.CONTINUE;
                }
                @Override public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) {
                    if (!attrs.isSymbolicLink()) return FileVisitResult.CONTINUE;
                    Path backing = resolveL2sTarget(file, realL2s);
                    if (backing != null) replacements.put(file, backing);
                    return FileVisitResult.CONTINUE;
                }
            });
        }
        int migrated = 0;
        for (Map.Entry<Path, Path> entry : replacements.entrySet()) {
            Path link = entry.getKey();
            Path backing = entry.getValue();
            if (!Files.isRegularFile(backing, LinkOption.NOFOLLOW_LINKS)) continue;
            Path temp = link.resolveSibling(MIGRATE_PREFIX + Long.toHexString(RANDOM.nextLong()) + ".tmp");
            try {
                Files.copy(backing, temp, StandardCopyOption.COPY_ATTRIBUTES, LinkOption.NOFOLLOW_LINKS);
                Files.move(temp, link, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
                migrated++;
            } finally {
                Files.deleteIfExists(temp);
            }
        }
        // Delete unreferenced .l2s.* entries, then remove .l2s if completely empty.
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(realL2s)) {
            for (Path item : stream) {
                if (item.getFileName().toString().startsWith(".l2s.")) {
                    Files.deleteIfExists(item);
                }
            }
        } catch (IOException ignored) {}
        try (DirectoryStream<Path> remaining = Files.newDirectoryStream(realL2s)) {
            if (!remaining.iterator().hasNext()) Files.deleteIfExists(realL2s);
        } catch (IOException ignored) {}
        return migrated;
    }

    private static Path resolveL2sTarget(Path link, Path realL2s) {
        try {
            Path current = link;
            for (int hop = 0; hop < 3; hop++) {
                Path target = Files.readSymbolicLink(current);
                if (!target.isAbsolute()) {
                    target = current.getParent().resolve(target);
                }
                Path normalized = target.normalize();
                if (!normalized.startsWith(realL2s)) return null;
                String name = normalized.getFileName().toString();
                if (!name.startsWith(".l2s.")) return null;
                BasicFileAttributes attrs = Files.readAttributes(
                        normalized, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                if (attrs.isRegularFile()) return normalized;
                if (!attrs.isSymbolicLink()) return null;
                current = normalized;
            }
        } catch (IOException ignored) {}
        return null;
    }
}
