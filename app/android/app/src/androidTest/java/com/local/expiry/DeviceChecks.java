package com.local.expiry;

import android.app.*;
import android.content.*;
import android.database.sqlite.SQLiteDatabase;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.service.notification.StatusBarNotification;
import androidx.exifinterface.media.ExifInterface;
import com.google.zxing.*;
import com.google.zxing.common.BitMatrix;
import java.io.*;
import java.time.LocalDate;
import java.util.Calendar;

/** 只在独立的 .qa 安装中运行，不访问相册、相机或正式库存。 */
public final class DeviceChecks extends Instrumentation {
    private final Bundle report = new Bundle();
    private void check(boolean ok, String name) {
        if (!ok) throw new AssertionError(name);
        report.putString(name, "PASS");
    }
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        Context c = getTargetContext();
        try {
            check("com.local.expiry.qa".equals(c.getPackageName()), "isolated");
            check(c.checkSelfPermission("android.permission.INTERNET") != 0, "offline");
            images(c);
            reminders(c);
            finish(Activity.RESULT_OK, report);
        } catch (Throwable e) {
            report.putString("failure", e.toString());
            finish(Activity.RESULT_CANCELED, report);
        }
    }

    private void images(Context c) throws Exception {
        int before = ProductImages.count(c);
        File sample = File.createTempFile("sample", ".jpg", c.getCacheDir());
        Uri input = Uri.fromFile(sample);
        try {
            try {
                ProductImages.compress(c, input);
                throw new AssertionError("empty file");
            } catch (IOException expected) { check(ProductImages.count(c) == before, "bad_image"); }
            Bitmap image = Bitmap.createBitmap(2400, 1000, Bitmap.Config.ARGB_8888);
            image.eraseColor(Color.WHITE);
            try (FileOutputStream out = new FileOutputStream(sample)) {
                image.compress(Bitmap.CompressFormat.JPEG, 90, out);
            }
            image.recycle();
            ExifInterface exif = new ExifInterface(sample.getPath());
            exif.setAttribute(ExifInterface.TAG_ORIENTATION, "6");
            exif.setAttribute(ExifInterface.TAG_ARTIST, "device-check");
            exif.saveAttributes();
            File copy = new File(ProductImages.compress(c, input));
            try {
                Bitmap result = BitmapFactory.decodeFile(copy.getPath());
                check(result.getWidth() == 500 && result.getHeight() == 1200, "resize_rotate");
                result.recycle();
                check(new ExifInterface(copy.getPath()).getAttribute(ExifInterface.TAG_ARTIST) == null,
                        "metadata_removed");
                check(ProductImages.count(c) == before + 1, "private_copy");
                try {
                    ProductImages.readCode(c, input);
                    throw new AssertionError("blank accepted");
                } catch (NotFoundException expected) { check(true, "blank_rejected"); }
            } finally { copy.delete(); }
            check(ProductImages.count(c) == before && sample.exists(), "remove_copy_only");
            String code = "5901234123457";
            BitMatrix bars = new MultiFormatWriter().encode(code, BarcodeFormat.EAN_13, 800, 300);
            Bitmap barcode = Bitmap.createBitmap(800, 300, Bitmap.Config.ARGB_8888);
            for (int x = 0; x < 800; x++) {
                for (int y = 0; y < 300; y++) barcode.setPixel(x, y, bars.get(x,y) ? Color.BLACK : Color.WHITE);
            }
            try (FileOutputStream out = new FileOutputStream(sample)) {
                barcode.compress(Bitmap.CompressFormat.JPEG, 95, out);
            }
            barcode.recycle();
            check(code.equals(ProductImages.readCode(c, input)) &&
                    code.equals(ProductImages.readCode(c, input)) && ProductImages.count(c) == before,
                    "repeat_ean13_without_copy");
        } finally { sample.delete(); }
    }
    private static String notice(NotificationManager manager, int id) {
        for (StatusBarNotification n : manager.getActiveNotifications()) {
            if (n.getId() == id) return n.getNotification().extras.getString(Notification.EXTRA_TEXT);
        }
        return null;
    }
    private static boolean scheduled(Context c) {
        return PendingIntent.getBroadcast(c, 32, new Intent(c, Reminder.class),
                PendingIntent.FLAG_NO_CREATE | PendingIntent.FLAG_IMMUTABLE) != null;
    }
    private void reminders(Context c) throws Exception {
        NotificationManager manager = c.getSystemService(NotificationManager.class);
        SharedPreferences p = Reminder.prefs(c);
        check(!c.getDatabasePath("expiry.db").exists(), "fresh_qa_db");
        try (SQLiteDatabase db = c.openOrCreateDatabase("expiry.db", 0, null)) {
            db.execSQL("CREATE TABLE lot(qty INTEGER, expiry TEXT, critical TEXT)");
            String today = LocalDate.now().toString();
            String yesterday = LocalDate.now().minusDays(1).toString();
            String tomorrow = LocalDate.now().plusDays(1).toString();
            db.execSQL("INSERT INTO lot VALUES(0,?,?),(1,'',''),(1,?,?)",
                    new Object[]{yesterday,yesterday,tomorrow,tomorrow});
            p.edit().putBoolean("reminder_enabled",true).remove("lastNotice").commit();
            Reminder.send(c, false);
            check(notice(manager,33) == null && !p.contains("lastNotice"), "nothing_due");
            db.execSQL("INSERT INTO lot VALUES(1,?,?),(1,?,?)",
                    new Object[]{today,today,yesterday,yesterday});
            if (!Reminder.allowed(c)) {
                Reminder.send(c, false);
                check(!p.contains("lastNotice") && notice(manager,33) == null, "permission_denied");
                return;
            }
            Reminder.send(c, true);
            SystemClock.sleep(1000);
            String expected = "临期 1 批，已过期 1 批";
            check(expected.equals(notice(manager,34)) && !p.contains("lastNotice"), "test_notice");
            Calendar next = Calendar.getInstance();
            next.add(Calendar.SECOND, 72);
            p.edit().putInt("reminder_hour",next.get(Calendar.HOUR_OF_DAY))
                    .putInt("reminder_minute",next.get(Calendar.MINUTE)).commit();
            new Reminder().onReceive(c, new Intent(Intent.ACTION_BOOT_COMPLETED));
            check(scheduled(c) && notice(manager,33) == null, "boot_handler");
            long deadline = SystemClock.elapsedRealtime() + 110000;
            while (notice(manager,33) == null && SystemClock.elapsedRealtime() < deadline) SystemClock.sleep(500);
            check(expected.equals(notice(manager,33)) && today.equals(p.getString("lastNotice","")), "timed_notice");
            manager.cancel(33);
            SystemClock.sleep(1000);
            Reminder.send(c, false);
            SystemClock.sleep(1000);
            check(notice(manager,33) == null && expected.equals(notice(manager,34)), "same_day_suppressed");
            p.edit().remove("lastNotice").putBoolean("reminder_enabled",false).commit();
            Reminder.schedule(c);
            Reminder.send(c, false);
            check(!scheduled(c) && !p.contains("lastNotice"), "disabled");
        } finally {
            p.edit().clear().commit();
            Reminder.schedule(c);
            manager.cancelAll();
            c.deleteDatabase("expiry.db");
        }
    }
}
