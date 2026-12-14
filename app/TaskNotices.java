package io.github.kouzakiumi.pcldesk;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.provider.Settings;
import android.service.notification.StatusBarNotification;
import java.util.HashSet;
import java.util.Set;

/** Main-thread bridge for optional local task notifications. No service,
 * receiver, network request, or action on the user's behalf. */
final class TaskNotices {
    static final String PREFERENCE = "taskNotices";
    static final String FROM_NOTICE = "io.github.kouzakiumi.pcldesk.TASK_NOTICE";
    // A just-posted notification may not yet be listed by getActiveNotifications().
    private static final Set<String> posted = new HashSet<>();

    private static NotificationManager manager(Context context) {
        return context.getSystemService(NotificationManager.class);
    }

    /** Only invoked in response to the user's explicit opt-in. */
    static boolean enable(Context context) {
        try {
            NotificationChannel channel = new NotificationChannel(TaskNotice.CHANNEL,
                    "任务提醒", NotificationManager.IMPORTANCE_DEFAULT);
            channel.setDescription("在后台提醒审批、提问、任务完成和异常");
            manager(context).createNotificationChannel(channel);
            return true;
        } catch (RuntimeException unavailable) {
            return false;
        }
    }

    /** Querying status must not create a channel or trigger a permission dialog. */
    static boolean permitted(Context context) {
        try {
            NotificationManager nm = manager(context);
            if (!nm.areNotificationsEnabled()) return false;
            NotificationChannel channel = nm.getNotificationChannel(TaskNotice.CHANNEL);
            return channel == null || channel.getImportance() != NotificationManager.IMPORTANCE_NONE;
        } catch (RuntimeException unavailable) {
            return false;
        }
    }

    static boolean post(Activity activity, TaskNotice event) {
        if (event == null || !permitted(activity)) return false;
        try {
            NotificationManager nm = manager(activity);
            if (nm.getNotificationChannel(TaskNotice.CHANNEL) == null) return false;
            // Launcher semantics bring an existing task to the front, including
            // its current Flutter route. A cold start can only show the desk.
            Intent launch = Intent.makeMainActivity(new ComponentName(activity, Desk.class))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    .putExtra(FROM_NOTICE, true);
            PendingIntent tap = PendingIntent.getActivity(activity, TaskNotice.ID, launch,
                    PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
            Notification notice = new Notification.Builder(activity, TaskNotice.CHANNEL)
                    .setSmallIcon(R.drawable.running)
                    .setContentTitle("Phanthy Pocket")
                    .setContentText(event.text)
                    .setLocalOnly(true)
                    .setVisibility(Notification.VISIBILITY_SECRET)
                    .setOnlyAlertOnce(true)
                    .setAutoCancel(true)
                    .setContentIntent(tap)
                    .build();
            nm.notify(event.tag, TaskNotice.ID, notice);
            posted.add(event.tag);
            return true;
        } catch (RuntimeException denied) {
            return false;
        }
    }

    static void clear(Context context) {
        try {
            NotificationManager nm = manager(context);
            // Include surviving notices after process death. Never cancelAll:
            // Host must continue showing its independent ongoing notification.
            try {
                for (StatusBarNotification row : nm.getActiveNotifications()) {
                    if (TaskNotice.owns(row.getId(), row.getTag(), row.getNotification().getChannelId()))
                        posted.add(row.getTag());
                }
            } finally {
                for (String tag : posted) nm.cancel(tag, TaskNotice.ID);
                posted.clear();
            }
        } catch (RuntimeException unavailable) {
            // An unavailable notification service must not block app resumption.
        }
    }

    static boolean settings(Activity activity) {
        try {
            activity.startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, activity.getPackageName()));
            return true;
        } catch (RuntimeException notSupported) {
            try {
                activity.startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", activity.getPackageName(), null)));
                return true;
            } catch (RuntimeException unavailable) {
                return false;
            }
        }
    }
}
