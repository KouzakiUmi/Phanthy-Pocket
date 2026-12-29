package io.github.kouzakiumi.pcldesk;
import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.ZipEntry;
public class GuestCodeoTest {
    static void check(boolean ok){if(!ok)throw new AssertionError();}
    static void file(Path root,String name,String text)throws Exception{
        Path p=root.resolve(name);Files.createDirectories(p.getParent());Files.writeString(p,text);
    }
    static final String bin="opt/pcl/codeo/node_modules/.bin/";
    static void fake(Path root,String value)throws Exception{
        file(root,bin+"bun",value);
        file(root,bin+"phanthy-codeo",value);
    }
    // ZIP sizes and CRCs of the real test and public builds. No APK or user data in CI.
    private static Guest.Image image(long runtimeSize,long runtimeCrc,long agentCrc,long codeoSize,long codeoCrc) throws Exception {
        long[] sizes={runtimeSize,453673,codeoSize};
        long[] crcs={runtimeCrc,agentCrc,codeoCrc};
        ZipEntry[] assets=new ZipEntry[3];
        for(int i=0;i<assets.length;i++){
            assets[i]=new ZipEntry("fixture-"+i);
            assets[i].setSize(sizes[i]);assets[i].setCrc(crcs[i]);
        }
        return new Guest.Image(assets);
    }
    public static void main(String... a)throws Exception {
        Guest.Image old=image(126990436,521491172,3630509186L,73042086,4072989405L);
        Guest.Image personal=image(126990436,521491172,3630509186L,73042042,2707968610L);
        Guest.Image published=image(127847776,1494404212,3630509186L,73042042,2707968610L);
        if(a.length!=0){
            old=new Guest.Image(a[0]);personal=new Guest.Image(a[1]);
            if(a.length>2) published=new Guest.Image(a[2]);
        }
        check(old.base.equals(personal.base)&&!old.stamp.equals(personal.stamp));
        check(!published.base.equals(personal.base));
        verifyUpgrade(old,personal,published);
        verifyUpgrade(old,published,published);
        verifyTawcroot();
    }

    static void verifyTawcroot() throws Exception {
        Path staging = Files.createTempDirectory("pocket-tawcroot-test");
        try {
            Path devView = staging.resolve("dev-view");
            TawcrootSupport.writeDevView(devView.toFile());
            check(Files.readSymbolicLink(devView.resolve("random")).equals(Paths.get("/dev/urandom")));
            check(Files.readSymbolicLink(devView.resolve("fd")).equals(Paths.get("/proc/self/fd")));
            check(Files.readSymbolicLink(devView.resolve("stdin")).equals(Paths.get("/proc/self/fd/0")));
            check(Files.readSymbolicLink(devView.resolve("stdout")).equals(Paths.get("/proc/self/fd/1")));
            check(Files.readSymbolicLink(devView.resolve("stderr")).equals(Paths.get("/proc/self/fd/2")));
            // Idempotent rewrite
            TawcrootSupport.writeDevView(devView.toFile());

            List<String> args = TawcrootSupport.buildArgs(
                    "/data/app/lib", "/data/rt/rootfs", devView.toString(), "/data/rt/home",
                    true, "/usr/bin", "UTC", "/opt/node/bin/node", "-v");
            check(args.get(0).equals("/data/app/lib/libtawcroot.so"));
            check(args.contains("-s") && args.contains("-r") && args.contains("--"));
            check(args.contains(devView.toString() + ":/dev"));
            check(args.contains("/data/rt/rootfs/var/lib/pcl/shm:/dev/shm"));
            check(args.contains("/data/rt/home:/root"));
            check(args.contains("/apex:/apex"));
            check(args.stream().noneMatch(s -> s.contains("libproot") || s.contains("PROOT_")));
            check(args.get(args.size() - 2).equals("/opt/node/bin/node"));
            check(args.get(args.size() - 1).equals("-v"));

            // Verify atomic migration of two-hop and one-hop legacy PRoot .l2s links
            Path rootfs = staging.resolve("rootfs");
            Path home = staging.resolve("home");
            Path l2s = home.resolve(".l2s");
            Files.createDirectories(rootfs.resolve("opt"));
            Files.createDirectories(home.resolve("workspace"));
            Files.createDirectories(l2s);
            Path realFile = l2s.resolve(".l2s.data0001.0002");
            Files.writeString(realFile, "hardlink-payload");
            Path hop = l2s.resolve(".l2s.data0001");
            Files.createSymbolicLink(hop, realFile);
            Path guestLinkA = rootfs.resolve("opt/a.txt");
            Path guestLinkB = home.resolve("workspace/b.txt");
            Path unrelated = rootfs.resolve("opt/other.txt");
            Files.writeString(unrelated, "ordinary");
            Path normalSym = rootfs.resolve("opt/sym.txt");
            Files.createSymbolicLink(normalSym, Paths.get("other.txt"));
            Files.createSymbolicLink(guestLinkA, hop);
            Files.createSymbolicLink(guestLinkB, realFile);

            int migrated = TawcrootSupport.migrateProotLinks(rootfs.toFile(), home.toFile());
            check(migrated == 2);
            check(Files.isRegularFile(guestLinkA, LinkOption.NOFOLLOW_LINKS));
            check(Files.isRegularFile(guestLinkB, LinkOption.NOFOLLOW_LINKS));
            check(Files.readString(guestLinkA).equals("hardlink-payload"));
            check(Files.readString(guestLinkB).equals("hardlink-payload"));
            check(Files.isSymbolicLink(normalSym));
            check(!Files.exists(l2s));
            check(TawcrootSupport.migrateProotLinks(rootfs.toFile(), home.toFile()) == 0);
            System.out.println("PASS tawcroot dev-view, args, and legacy .l2s migration");
        } finally {
            try (var files = Files.walk(staging)) {
                for (Path path : files.sorted(Comparator.reverseOrder()).toList()) {
                    if (!path.toAbsolutePath().normalize().startsWith(staging.toAbsolutePath().normalize()))
                        throw new IOException();
                    Files.delete(path);
                }
            }
        }
    }

    static void verifyUpgrade(Guest.Image before,Guest.Image after,Guest.Image published)throws Exception {
        Path staging=Files.createTempDirectory("pocket-codeo-test");
        try{
            Path root=staging.resolve("rootfs"), next=staging.resolve("installing"),old=staging.resolve("previous-codeo"),live=root.resolve("opt/pcl/codeo");
            for(String user:new String[]{"usr/bin/env","usr/bin/bash","opt/node/bin/node","opt/node/bin/npm","opt/pcl/node_modules/.bin/pcl","opt/node/lib/libatomic.so.1","etc/ssl/certs/ca-certificates.crt","usr/bin/user-installed-tool","var/lib/dpkg/status"})file(root,user,"kept");
            file(staging,"home/workspace/demo","untouched");
            fake(root,"20");file(root,before.stamp,"");
            Path workspace=staging.resolve("home/workspace");
            check(after.matchesTools(root.toFile()));
            check(!Guest.ready(root.toFile(),workspace.toFile(),published));
            check(!published.installed(root.toFile())); // different Codeo
            Files.writeString(root.resolve(before.stamp),"unrelated");
            check(!after.matchesTools(root.toFile()));
            Files.writeString(root.resolve(before.stamp),"");
            Files.move(live,old);
            Guest.recoverCodeo(root.toFile(),after);
            check(Files.readString(root.resolve(bin+"bun")).equals("20"));
            Files.move(live,old);fake(root,"incomplete");
            Guest.recoverCodeo(root.toFile(),after);
            check(Files.readString(root.resolve(bin+"bun")).equals("20"));
            fake(next,"21");Files.delete(root.resolve("usr/bin/env"));
            try{Guest.switchCodeo(root.toFile(),next.toFile(),after);throw new AssertionError();}catch(IOException ok){}
            check(Files.readString(root.resolve(bin+"bun")).equals("20"));
            check(Files.exists(root.resolve(before.stamp))&&!Files.exists(root.resolve(after.stamp)));
            file(root,"usr/bin/env","kept");
            Guest.switchCodeo(root.toFile(),next.toFile(),after);
            check(Files.readString(root.resolve(bin+"bun")).equals("21"));
            check(!Files.exists(root.resolve(before.stamp))&&Files.isRegularFile(root.resolve(after.stamp)));
            check(!Files.exists(old));
            check(Guest.ready(root.toFile(),workspace.toFile(),published));
            check(!Guest.ready(root.toFile(),staging.resolve("missing").toFile(),published));
            // Reuse a known test environment without rewriting its marker or its packages.
            if (!after.stamp.equals(published.stamp)) check(!Files.exists(root.resolve(published.stamp)));
            Guest.Image differentNode=image(127847776,1494404213,3630509186L,73042042,2707968610L);
            Guest.Image differentPcl=image(127847776,1494404212,3630509187L,73042042,2707968610L);
            for(Guest.Image other:List.of(differentNode,differentPcl)){
                check(!other.matchesTools(root.toFile()));
                check(!Guest.ready(root.toFile(),workspace.toFile(),other));
            }
            Files.delete(root.resolve("opt/node/bin/node"));
            check(!Guest.ready(root.toFile(),workspace.toFile(),published));
            file(root,"opt/node/bin/node","kept");
            Files.writeString(root.resolve(after.stamp),"not a completion marker");
            check(!Guest.ready(root.toFile(),workspace.toFile(),published));
            Files.writeString(root.resolve(after.stamp),"");
            Files.createDirectories(old);file(old,"old","20");
            Guest.recoverCodeo(root.toFile(),published);
            check(!Files.exists(old));
            check(Files.readString(root.resolve(bin+"bun")).equals("21"));
            check(Files.readString(staging.resolve("home/workspace/demo")).equals("untouched"));
            for(String user:new String[]{"usr/bin/user-installed-tool","var/lib/dpkg/status","opt/pcl/node_modules/.bin/pcl"})check(Files.readString(root.resolve(user)).equals("kept"));
            System.out.println("PASS Codeo upgrade, recovery, rollback, apt and project retention, public compatibility: "+after.base);
        }finally{
            try(var files=Files.walk(staging)){
                for(Path path:files.sorted(Comparator.reverseOrder()).toList()){
                    if(!path.toAbsolutePath().normalize().startsWith(staging.toAbsolutePath().normalize()))throw new IOException();
                    Files.delete(path);
                }
            }
        }
    }
}
