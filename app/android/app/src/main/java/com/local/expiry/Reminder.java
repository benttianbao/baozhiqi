package com.local.expiry;

import android.Manifest;
import android.content.pm.PackageManager;
import android.app.*;
import android.content.*;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.os.Build;
import java.time.LocalDate;
import java.util.Calendar;

/** M9 每日按本地日历重新排程。仅查询活动批次，不唤醒 Flutter。 */
public class Reminder extends BroadcastReceiver {
    static final String CHANNEL = "daily_expiry";
    static SharedPreferences prefs(Context c) {
        return c.getSharedPreferences("settings", Context.MODE_PRIVATE);
    }
    static boolean allowed(Context c) {
        NotificationManager manager = c.getSystemService(NotificationManager.class);
        NotificationChannel channel = manager.getNotificationChannel(CHANNEL);
        return manager.areNotificationsEnabled() && (channel == null || channel.getImportance() != 0);
    }
    static void schedule(Context c) {
        SharedPreferences p = prefs(c);
        AlarmManager alarms = c.getSystemService(AlarmManager.class);
        Intent receiver = new Intent(c, Reminder.class);
        if (!p.getBoolean("reminder_enabled", false)) {
            PendingIntent old = PendingIntent.getBroadcast(c, 32, receiver,
                    PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_NO_CREATE);
            if (old != null) {
                alarms.cancel(old);
                old.cancel();
            }
            return;
        }
        // 相同 PendingIntent 会替换旧任务，无需先取消再注册。
        PendingIntent pi = PendingIntent.getBroadcast(c, 32, receiver,
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Calendar next = nextAlarm(Calendar.getInstance(), p.getInt("reminder_hour", 9),
                p.getInt("reminder_minute", 0));
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.getTimeInMillis(), pi);
    }
    static Calendar nextAlarm(Calendar now, int hour, int minute) {
        Calendar next = (Calendar) now.clone();
        next.set(Calendar.HOUR_OF_DAY, hour);
        next.set(Calendar.MINUTE, minute);
        next.set(Calendar.SECOND, 0);
        next.set(Calendar.MILLISECOND, 0);
        if (!next.after(now)) next.add(Calendar.DATE, 1);
        return next;
    }
    @Override public void onReceive(Context c, Intent i) {
        schedule(c);
        if (i.getAction() != null || !prefs(c).getBoolean("reminder_enabled",false)) return;
        PendingResult pending = goAsync();
        new Thread(() -> {
            try { send(c, false); }
            catch (RuntimeException e) { android.util.Log.e("Expiry","读取提醒失败",e); }
            finally { pending.finish(); }
        }).start();
    }
    static boolean shouldSend(boolean allowed, boolean enabled, boolean test, String today, String last) {
        return allowed && (test || (enabled && !today.equals(last)));
    }
    static synchronized void send(Context c, boolean test) {
        SharedPreferences p = prefs(c);
        String date = LocalDate.now().toString();
        if (!shouldSend(allowed(c), p.getBoolean("reminder_enabled",false), test,
                date, p.getString("lastNotice", ""))) return;
        int near, expired;
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(c.getDatabasePath("expiry.db").getPath(), null, SQLiteDatabase.OPEN_READONLY);
             Cursor row = db.rawQuery("SELECT COUNT(*), SUM(CASE WHEN expiry < ? THEN 1 ELSE 0 END) FROM lot WHERE qty>0 AND expiry<>'' AND critical<=?", new String[]{date,date})) {
            row.moveToFirst();
            expired = row.getInt(1);
            near = row.getInt(0) - expired;
        }
        if (!test && near+expired == 0) return;
        NotificationManager manager = c.getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel(CHANNEL, "每日临期提醒", NotificationManager.IMPORTANCE_DEFAULT));
        PendingIntent open = PendingIntent.getActivity(c, 1, new Intent(c,MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP),PendingIntent.FLAG_IMMUTABLE);
        Notification notice = new Notification.Builder(c,CHANNEL)
            .setSmallIcon(R.drawable.ic_notif).setAutoCancel(true).setContentIntent(open)
            .setContentTitle(test ? "保质期管家 · 测试通知" : "今日库存提醒")
            .setContentText("临期 "+near+" 批，已过期 "+expired+" 批").build();
        if (Build.VERSION.SDK_INT >= 33 && c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return;
        manager.notify(test ? 34 : 33,notice);
        // 后台广播返回前完成去重日期落盘，避免进程退出后当天重复发送。
        if (!test && !prefs(c).edit().putString("lastNotice",date).commit()) {
            android.util.Log.w("Expiry", "无法保存提醒日期");
        }
    }
}
