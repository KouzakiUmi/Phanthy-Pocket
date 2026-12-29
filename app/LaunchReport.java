package io.github.kouzakiumi.pcldesk;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Only fixed labels and bounded numbers may cross the CLI/UI boundary. */
final class LaunchReport {
    private static final Pattern HTTP = Pattern.compile("Phanthy request failed \\(([45][0-9]{2})\\)");
    private static final Pattern COUNT = Pattern.compile("模型列表已刷新，共\\s*(\\d{1,6})\\s*个模型");
    private static final Pattern CHECK = Pattern.compile("^CHECK (bun|codeo|node|uid) ([0-9.]{1,16}|SIG[A-Z]{2,10}|E[A-Z]{2,16}|FAIL[0-9]{1,3}|TIMEOUT|OTHER)$");
    private static final Pattern SIGNAL = Pattern.compile("(?i)signal\\s+(\\d{1,2})\\b");
    private static final Pattern CODE = Pattern.compile("\\b(ENOTFOUND|EAI_AGAIN|ECONNRESET|ECONNREFUSED|EACCES|ENOENT|EPERM|EADDRINUSE|ENOSPC|ETIMEDOUT|ERR_[A-Z_]{1,28}|UND_ERR_[A-Z_]{1,25}|EHOSTUNREACH|ENETUNREACH)\\b");
    String stage, failure, count;
    StringBuilder versions = new StringBuilder();
    boolean catalog;
    LaunchReport(String action){
        catalog="models".equals(action);
        stage=catalog?"PCL 模型目录":"官方 PCL";
    }
    void observe(String line){
        Matcher check=CHECK.matcher(line);
        if(check.matches()){
            if(versions.length()!=0) versions.append(" · ");
            versions.append("uid".equals(check.group(1)) ? "tawcroot 模拟 UID" : check.group(1)).append(' ').append(check.group(2)); return;
        }
        if(line.contains("正在获取模型列表")||line.contains("正在刷新模型列表")){
            catalog=true;stage="PCL 模型目录";
        }
        Matcher n=COUNT.matcher(line);if(n.find()) count=n.group(1);
        Matcher h=HTTP.matcher(line);
        if(h.find()){
            String http=h.group(1);
            String tip;
            switch(http){
                case "401":tip="官方未接受当前登录，请重新登录。";break;
                case "403":tip="服务端拒绝了目录请求，请核对账号使用权限。";break;
                case "429":tip="服务端限流，请稍后手动重试。";break;
                default:tip="官方服务未返回模型目录。";
            }
            failure="Phanthy HTTP "+http+"。"+tip;return;
        }
        if(failure!=null && failure.startsWith("Phanthy HTTP"))return;
        if(line.contains("服务端未返回可用模型"))failure="官方未返回可用模型，请检查当前账号的模型权限。";
        else if(line.contains("Invalid authorization result"))failure="PCL 未接受浏览器返回的授权结果。";
        else if(line.contains("登录已失效")||line.contains("请先运行 pcl login")) failure="PCL 提示登录失效，请重新登录。";
        else if(line.contains("fetch failed"))failure="PCL 联网失败（fetch failed），请检查 DNS、网络或证书。";
        else if(line.contains("SIGSYS")||line.contains("signal 31")||line.contains("Bad system call"))failure="系统拒绝了程序的系统调用（SIGSYS）。";
        else if(line.contains("SIGSEGV")||line.contains("signal 11")||line.contains("Segmentation fault"))failure="Linux 程序异常退出（SIGSEGV）。";
        else if(line.contains("Cannot find module")||line.contains("Cannot find package"))failure="官方程序缺少可加载的模块。";
        else if(line.contains("error while loading shared libraries")) failure="Linux 运行库加载失败。";
        else if(line.contains("Unknown argument")||line.contains("Unknown command"))failure="官方程序不接受本次启动参数。";
        else if(line.contains("Permission denied"))failure="执行或访问文件时权限不足。";
        else if(line.contains("timed out")||line.contains("TimeoutError"))failure="操作超时。";
        else if (failure==null){
            Matcher m=CODE.matcher(line),sig=SIGNAL.matcher(line);
            if(m.find())failure="系统错误 "+m.group(1)+"。";
            else if(sig.find())failure="程序收到信号 "+sig.group(1)+"。";
            else if(line.contains("错误:")||line.contains("Error:"))failure="程序报告异常，未显示可能含隐私的原始内容。";
        }
    }
    String exit(int code){
        return stage+"失败（退出码 "+code+"）。"+(failure!=null?failure:
            catalog?"模型目录尚未就绪，请查看官方账号状态。":"可先运行离线检查或单独检查模型目录。");
    }
}
