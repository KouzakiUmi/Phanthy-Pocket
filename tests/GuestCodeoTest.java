package io.github.kouzakiumi.pcldesk;
import java.io.*;
import java.nio.file.*;
import java.util.*;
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
    public static void main(String... a)throws Exception {
        Path staging=Files.createTempDirectory("pocket-codeo-test");
        try{
            Guest.Image before=new Guest.Image(a[0]),after=new Guest.Image(a[1]);
            check(before.base.equals(after.base)&&!before.stamp.equals(after.stamp));
            Path root=staging.resolve("rootfs"), next=staging.resolve("installing"),old=staging.resolve("previous-codeo"),live=root.resolve("opt/pcl/codeo");
            for(String user:new String[]{"usr/bin/env","usr/bin/bash","opt/node/bin/node","opt/node/bin/npm","opt/pcl/node_modules/.bin/pcl","opt/node/lib/libatomic.so.1","etc/ssl/certs/ca-certificates.crt","usr/bin/user-installed-tool","var/lib/dpkg/status"})file(root,user,"kept");
            file(staging,"home/workspace/demo","untouched");
            fake(root,"20");file(root,before.stamp,"");
            check(after.matchesTools(root.toFile()));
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
            check(Files.readString(staging.resolve("home/workspace/demo")).equals("untouched"));
            for(String user:new String[]{"usr/bin/user-installed-tool","var/lib/dpkg/status","opt/pcl/node_modules/.bin/pcl"})check(Files.readString(root.resolve(user)).equals("kept"));
            System.out.println("PASS Codeo only upgrade, two interrupted swaps, rollback, apt, launcher, project, completion stamp");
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
