package io.github.kouzakiumi.pcldesk;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.os.IBinder;
import java.util.HashSet;
import java.util.Set;

/** A visible, temporary service for a user-opened CLI or terminal. The Activity
 * still owns the pipe. Android must never resurrect a terminated CLI session. */
public final class CliForeground extends Service {
    private static final String CHANNEL="pocket_cli_active";
    // Accessed only on Android's main thread. No Activity or project reference.
    private static final Set<Object> owners=new HashSet<>();
    private static CliForeground live;

    static Object acquire(Context context) {
        Object key=new Object();
        owners.add(key);
        try{
            context.startForegroundService(new Intent(context,CliForeground.class));
            return key;
        }catch(RuntimeException unavailable){
            owners.remove(key);
            return null;
        }
    }
    static void release(Object key){
        if(key!=null && owners.remove(key) && owners.isEmpty() && live!=null){
            live.stopForeground(STOP_FOREGROUND_REMOVE);
            live.stopSelf();
        }
    }
    @Override public IBinder onBind(Intent ignored){return null;}
    @Override public int onStartCommand(Intent intent,int flags,int id){
        live=this;
        try {
            NotificationManager manager=getSystemService(NotificationManager.class);
            manager.createNotificationChannel(new NotificationChannel(CHANNEL,"本机 CLI 会话",NotificationManager.IMPORTANCE_LOW));
            Intent open=new Intent(Intent.ACTION_MAIN).setClass(this,Desk.class)
                    .addCategory(Intent.CATEGORY_LAUNCHER)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
            PendingIntent click=PendingIntent.getActivity(this,43,open,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
            startForeground(43,new Notification.Builder(this,CHANNEL)
                    .setSmallIcon(R.drawable.running).setContentTitle("Phanthy Pocket")
                    .setContentText("本机 CLI 会话正在运行，点按返回")
                    .setContentIntent(click).setOngoing(true).setOnlyAlertOnce(true)
                    .setVisibility(Notification.VISIBILITY_SECRET).build());
        } catch(RuntimeException denied){
            stopSelf(id);
            return START_NOT_STICKY;
        }
        if(owners.isEmpty()) {
            stopForeground(STOP_FOREGROUND_REMOVE);
            stopSelf(id);
        }
        return START_NOT_STICKY;
    }
    @Override public void onDestroy(){
        if(live==this)live=null;
        super.onDestroy();
    }
}
