package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.os.Handler;
import android.os.Looper;
import android.webkit.WebView;
import org.json.JSONObject;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.function.Consumer;

/** Single-record handoff between two renderers on the same paired page.
 * No JS-to-Java interface. Only whitelisted scalar preferences cross the pipe. */
final class WebChoice {
    private static final List<String> PROVIDERS=Arrays.asList("phanthy_launcher_openai","phanthy_launcher_anthropic","phanthy_launcher_compatible","phanthy");
    private static final List<String> DEPTH=Arrays.asList("none","minimal","low","medium","high","xhigh","max");
    private final LocalPage page;
    private final String dir,session,source;
    private final Map<String,Object> initial;
    private String draft=UUID.randomUUID().toString();
    private final Handler handler=new Handler(Looper.getMainLooper());
    private int epoch=0;
    private boolean closed=false;
    private final String marker="__pocket_choice_"+UUID.randomUUID();
    static String id(Object input){
        if(!(input instanceof String s)||s.isEmpty()||s.length()>256||s.chars().anyMatch(Character::isISOControl))return null;
        return s;
    }
    static Map<String,Object> clean(Object raw,boolean allowAuto){
        if(!(raw instanceof Map<?,?> values))return null;
        String model=id(values.get("modelID")),provider=id(values.get("providerID"));
        Map<String,Object> out=new HashMap<>();
        if(model!=null&&provider!=null&&PROVIDERS.contains(provider)){
            out.put("providerID",provider);
            out.put("modelID",model);
            String depth=id(values.get("variant"));
            if(depth!=null&&DEPTH.contains(depth))out.put("variant",depth);
        }else if(allowAuto && Boolean.TRUE.equals(values.get("auto"))) out.put("auto",true);
        else return null;
        String agent=id(values.get("agent"));
        if(agent!=null)out.put("agent",agent);
        return out;
    }
    WebChoice(Activity owner, LocalPage page,String dir,String session,Object choice)throws IOException{
        this.dir=dir;this.session=session;this.page=page;
        initial=clean(choice,true);
        try(InputStream in=owner.getAssets().open("web-choice.js");
            BufferedReader br=new BufferedReader(new InputStreamReader(in,StandardCharsets.UTF_8))){
            StringBuilder text=new StringBuilder();
            for(String line;(line=br.readLine())!=null;)text.append(line).append('\n');
            source=text.toString();
        }
    }
    void close(){closed=true;epoch++;}
    void prepare(WebView web,String fallback,Consumer<String> load){
        run(web,true,result->{
            String ref=result==null?"":result.optString("draft","");
            if(session==null&&ref.matches("[a-f0-9-]{36}")){
                draft=ref;
                load.accept(page.entry(null,null)+"new-session?draftId="+draft);
            }else load.accept(fallback);
        });
    }
    void read(WebView web,Consumer<Map<String,Object>> done){
        run(web,false,result->{
            if(result==null){done.accept(null);return;}
            Map<String,Object> fields=new HashMap<>();
            for(String k:new String[]{"providerID","modelID","variant","agent"})fields.put(k,result.opt(k));
            done.accept(clean(fields,false));
        });
    }
    private boolean valid(WebView web){return !closed && web!=null && page.sameOrigin(web.getUrl());}

    private void run(WebView web,boolean write,Consumer<JSONObject> callback){
        if(!valid(web)){callback.accept(null);return;}
        int seq=++epoch;
        Map<String,Object> fields=new HashMap<>();
        fields.put("origin","http://127.0.0.1:"+page.port);
        fields.put("dir",dir);
        if(session!=null)fields.put("session",session);
        fields.put("draft",draft);
        fields.put("write",write);
        if(initial!=null)fields.put("choice",initial);
        String data=Base64.getEncoder().encodeToString(new JSONObject(fields).toString().getBytes(StandardCharsets.UTF_8));
        // evaluateJavascript cannot await a Promise. Leave the filtered result
        // in this document's session storage for one bounded read, then remove it.
        String token=marker+seq;
        String js="(()=>{const a=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('"+data+"'),c=>c.charCodeAt(0))));"+
                "if(location.origin!==a.origin)return false;const finish=v=>sessionStorage.setItem('"+token+"',JSON.stringify(v||{}));"+
                "("+source+")(a).then(finish,()=>finish(null));return true})()";
        Consumer<JSONObject> finish=value->{
            if(closed||epoch!=seq)return;
            epoch++;
            callback.accept(value);
        };
        handler.postDelayed(()->finish.accept(null),write?1700:950);
        try{
            web.evaluateJavascript(js,ok->{
                if(!"true".equals(ok)){finish.accept(null);return;}
                Runnable poll=new Runnable(){
                    @Override public void run(){
                        if(seq!=epoch||closed)return;
                        if(!valid(web)){finish.accept(null);return;}
                        try{
                            web.evaluateJavascript("(()=>{const k='"+token+"',v=sessionStorage.getItem(k);"+
                                    "if(!v)return null;sessionStorage.removeItem(k);return JSON.parse(v)})()",value->{
                                if(seq!=epoch||closed)return;
                                if(value==null||"null".equals(value)){handler.postDelayed(this,25);return;}
                                try{finish.accept(value.length()<4096?new JSONObject(value):null);}
                                catch(Exception invalid){finish.accept(null);}
                            });
                        }catch(RuntimeException invalid){finish.accept(null);}
                    }
                };
                poll.run();
            });
        }catch(RuntimeException invalid){finish.accept(null);}
    }
}
