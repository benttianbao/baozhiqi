package com.local.expiry;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.MultiFormatWriter;
import com.google.zxing.NotFoundException;
import com.google.zxing.common.BitMatrix;
import java.io.*;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.Calendar;
import java.util.TimeZone;
import org.junit.Test;
import static org.junit.Assert.*;

public class OfflineTest {
    @Test public void localizedWidgetsPreserveProductNamesAndExpiryBoundary(){
        WidgetData data=new WidgetData(java.time.LocalDateTime.of(2026,12,17,10,15));
        data.language="English";
        assertEquals("No records",data.summary());
        data.row(1,1,"临期",1,"2026-12-17","10:15","2026-12-10");
        assertEquals("临期 · Expired 10:15",data.titles.get(0));
        assertEquals("Due soon 0 · Expired 1 · Due today 1",data.summary());
        data.language="繁體中文";
        assertEquals("臨期 0 · 已過期 1 · 今天到期 1",data.summary());
        assertEquals("已歸檔",data.label("已归档"));
        data.language="unknown";
        assertEquals("已过期",data.label("已过期"));
    }
    @Test public void widgetCountsAndOrder(){
        java.time.LocalDateTime now=java.time.LocalDateTime.of(2026,12,17,10,15);
        WidgetData data=new WidgetData(now);
        assertEquals("还没有记录",data.summary());
        data.row(1,1,"甲",1,"2026-12-16","","2026-12-09");
        data.row(2,1,"甲",1,"2026-12-16","","2026-12-09");
        data.row(3,3,"乙",1,"2026-12-17","10:15","2026-12-10");
        data.row(4,4,"丙",1,"2026-12-17","10:16","2026-12-10");
        data.row(5,5,"丁",1,"2026-12-17","","2026-12-10");
        data.row(6,6,"另一条",1,"","","");
        data.row(7,7,"归档",0,"2026-12-17","","2026-12-10");
        assertEquals(Arrays.asList(1L,3L,4L),data.lots);
        assertEquals(5,data.active.size());assertEquals(1,data.archived.size());
        assertEquals("临期 2 · 已过期 2 · 今天到期 3",data.summary());
        assertEquals(now.plusMinutes(1),data.next);
    }
    @Test public void widgetNoExpiry(){
        WidgetData data=new WidgetData(java.time.LocalDateTime.of(2028,2,29,23,59));
        data.row(1,1,"物品",1,"","","");
        assertEquals("物品 · 无到期日",data.titles.get(0));
        assertEquals(java.time.LocalDateTime.of(2028,3,1,0,0),data.next);
        assertTrue(data.near.isEmpty()&&data.expired.isEmpty());
    }
    @Test public void intervalOptions() {
        assertEquals(86400000L,BackupFile.period(1));
        assertEquals(604800000L,BackupFile.period(7));
        assertThrows(IllegalArgumentException.class,()->BackupFile.period(0));
        assertThrows(IllegalArgumentException.class,()->BackupFile.period(-1));
    }
    @Test public void scheduledBlocks() throws Exception {
        File meta=File.createTempFile("meta",".tmp"),photo=File.createTempFile("photo",".jpg");
        byte[] first="{\"lot\":[]}".getBytes("UTF-8"),second={(byte)255,(byte)216,(byte)255,(byte)217};
        try{
            Files.write(meta.toPath(),first);Files.write(photo.toPath(),second);
            ByteArrayOutputStream output=new ByteArrayOutputStream();
            byte[] digest=BackupFile.write(meta,Arrays.asList(photo),output);
            assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(output.toByteArray()),digest);
            DataInputStream in=new DataInputStream(new ByteArrayInputStream(output.toByteArray()));
            byte[] magic=new byte[8];in.readFully(magic);assertEquals("BZQ-7.1\n",new String(magic,"US-ASCII"));
            for(byte[] data:new byte[][]{first,second}){
                assertEquals(data.length,in.readInt());
                byte[] sha=new byte[32],body=new byte[data.length];
                in.readFully(sha);in.readFully(body);
                assertArrayEquals(data,body);
                assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(data),sha);
            }
            assertEquals(-1,in.read());
            Files.write(photo.toPath(),new byte[]{1,2,3,4});
            assertThrows(IOException.class,()->BackupFile.write(meta,Arrays.asList(photo),output));
            Files.write(meta.toPath(),new byte[0]);
            assertThrows(IOException.class,()->BackupFile.write(meta,Arrays.asList(photo),output));
        } finally { Files.deleteIfExists(meta.toPath());Files.deleteIfExists(photo.toPath()); }
    }
    @Test public void csvEncoding() throws Exception {
        String csv="名称,数量\r\n牛奶,0\r\n";
        assertEquals(csv,CsvImport.read(new java.io.ByteArrayInputStream(("\uFEFF"+csv).getBytes("UTF-8"))));
        assertEquals(csv,CsvImport.read(new java.io.ByteArrayInputStream(csv.getBytes("GBK"))));
        assertEquals("",CsvImport.read(new java.io.ByteArrayInputStream(new byte[0])));
    }
    @Test(expected=IOException.class) public void csvBrokenEncoding() throws Exception {
        CsvImport.read(new java.io.ByteArrayInputStream(new byte[]{(byte)0x81}));
    }
    @Test(expected=IOException.class) public void csvBinary() throws Exception {
        CsvImport.read(new java.io.ByteArrayInputStream(new byte[]{0}));
    }
    @Test(expected=IOException.class) public void csvTooLarge() throws Exception {
        CsvImport.read(new java.io.ByteArrayInputStream(new byte[CsvImport.MAX+1]));
    }
    @Test public void sampleLongEdgeAndBoundary() throws Exception {
        assertEquals(1, ProductImages.sampleSize(1600, 800));
        assertEquals(2, ProductImages.sampleSize(600, 1601));
        assertEquals(4, ProductImages.sampleSize(4800, 2400));
        assertEquals(1, ProductImages.sampleSize(1, 1));
    }

    @Test public void invalidImageDimensions() {
        assertThrows(IOException.class, () -> ProductImages.sampleSize(-1, 1));
        assertThrows(IOException.class, () -> ProductImages.sampleSize(600, 0));
    }

    @Test public void repeatedEanInBothDirections() throws Exception {
        String code = "5901234123457";
        int w = 800, h = 250;
        BitMatrix bars = new MultiFormatWriter().encode(code, BarcodeFormat.EAN_13, w, h);
        int[] horizontal = new int[w * h], vertical = new int[w * h];
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                int color = bars.get(x, y) ? 0xff000000 : 0xffffffff;
                horizontal[y * w + x] = color;
                vertical[(w - 1 - x) * h + y] = color;
            }
        }
        assertEquals(code, ProductImages.readPixels(w, h, horizontal));
        assertEquals(code, ProductImages.readPixels(h, w, vertical));
        assertEquals(code, ProductImages.readPixels(w, h, horizontal));
    }

    @Test public void blankImageDoesNotYieldCode() {
        int[] pixels = new int[200 * 150];
        Arrays.fill(pixels, 0xffffffff);
        assertThrows(NotFoundException.class, () -> ProductImages.readPixels(200, 150, pixels));
    }

    @Test public void nextAlarmBeforeAndAtTime() {
        Calendar now = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai"));
        now.clear();
        now.set(2026, Calendar.DECEMBER, 31, 8, 59, 59);
        now.set(Calendar.MILLISECOND, 999);
        Calendar due = Reminder.nextAlarm(now, 9, 0);
        assertEquals(1, due.getTimeInMillis() - now.getTimeInMillis());
        Calendar tomorrow = Reminder.nextAlarm(due, 9, 0);
        assertEquals(2027, tomorrow.get(Calendar.YEAR));
        assertEquals(Calendar.JANUARY, tomorrow.get(Calendar.MONTH));
        assertEquals(1, tomorrow.get(Calendar.DAY_OF_MONTH));
        assertEquals(9, tomorrow.get(Calendar.HOUR_OF_DAY));
    }

    @Test public void sameDaySuppressedNextDayAllowed() {
        assertTrue(Reminder.shouldSend(true, true, false, "2026-12-16", ""));
        assertFalse(Reminder.shouldSend(true, true, false, "2026-12-16", "2026-12-16"));
        assertTrue(Reminder.shouldSend(true, true, false, "2026-12-17", "2026-12-16"));
        assertFalse(Reminder.shouldSend(true, false, false, "2026-12-17", ""));
    }

    @Test public void testNotificationStillNeedsPermission() {
        assertTrue(Reminder.shouldSend(true, false, true, "2026-12-16", "2026-12-16"));
        assertFalse(Reminder.shouldSend(false, false, true, "2026-12-16", ""));
        assertFalse(Reminder.shouldSend(false, true, false, "2026-12-16", ""));
    }
}
