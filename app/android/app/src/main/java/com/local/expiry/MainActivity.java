package com.local.expiry;

import android.Manifest;
import android.content.pm.PackageManager;
import android.content.*;
import android.net.Uri;
import android.os.Build;
import android.provider.MediaStore;
import android.provider.Settings;
import androidx.core.content.FileProvider;
import com.journeyapps.barcodescanner.ScanOptions;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.io.*;
import java.util.*;

/** M3、M9 系统相机、文件选择器、离线扫描与通知。 */
public class MainActivity extends FlutterActivity {
    private MethodChannel.Result pending;
    private MethodChannel widgetChannel;
    @Override protected void onNewIntent(Intent intent){
        super.onNewIntent(intent);
        if(TodayWidget.OPEN.equals(intent.getAction())){
            setIntent(intent);
            if(widgetChannel!=null)widgetChannel.invokeMethod("openWidget",null);
        }
    }
    private Map<String,Object> readWidget(){
        Intent intent=getIntent();
        if(intent==null||!TodayWidget.OPEN.equals(intent.getAction()))return null;
        Map<String,Object> args=new HashMap<>();
        args.put("state",intent.getStringExtra("state"));
        args.put("space",intent.getLongExtra("space",0));
        args.put("node",intent.getIntExtra("node",0));
        args.put("lot",intent.getLongExtra("lot",0));
        intent.setAction(null);
        return args;
    }
    private static final int PHOTO=61, PICK=62, SCAN=63, NOTICE=64, READ_CODE=65, WRITE_BACKUP=66, READ_BACKUP=67;
    private boolean scanBeep;
    private int backupDays;
    private static final int TREE=70;
    private File backupFile() {return new File(getCacheDir(),"inventory.bzq");}
    private File csvFile(){ return new File(getCacheDir(),"activities.csv"); }
    private static final int WRITE_CSV=68, READ_CSV=69;
    private static List<String> lunarMonth(int year,int month) {
        android.icu.util.TimeZone zone=android.icu.util.TimeZone.getTimeZone("Asia/Shanghai");
        android.icu.util.GregorianCalendar solar=new android.icu.util.GregorianCalendar(zone);
        android.icu.util.ChineseCalendar lunar=new android.icu.util.ChineseCalendar(zone);
        solar.clear();
        solar.set(year,month-1,1,12,0);
        int count=solar.getActualMaximum(Calendar.DAY_OF_MONTH);
        List<String> labels=new ArrayList<>();
        String digits="一二三四五六七八九十";
        for(int d=1;d<=count;d++){
            solar.set(Calendar.DAY_OF_MONTH,d);
            lunar.setTimeInMillis(solar.getTimeInMillis());
            int n=lunar.get(Calendar.DAY_OF_MONTH);
            int m=lunar.get(Calendar.MONTH);
            if(n==1){
                String leap=lunar.get(android.icu.util.Calendar.IS_LEAP_MONTH)==1?"闰":"";
                labels.add(leap+"正二三四五六七八九十冬腊".charAt(m)+"月");
            }else if(n==20||n==30){
                labels.add(n==20?"二十":"三十");
            }else{
                labels.add((n<=10?"初":n<20?"十":"廿")+digits.charAt((n-1)%10));
            }
        }
        return labels;
    }
    private File staging() {
        File dir = new File(getCacheDir(),"capture");
        dir.mkdirs();
        return new File(dir,"camera.jpg");
    }
    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        widgetChannel=new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),"expiry/widget");
        widgetChannel.setMethodCallHandler((call,result)->{
            if("destination".equals(call.method)){result.success(readWidget());return;}
            if("refresh".equals(call.method)){
                new Thread(()->TodayWidget.refresh(getApplicationContext())).start();
                result.success(null);return;
            }
            result.notImplemented();
        });
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),"expiry/device")
            .setMethodCallHandler((call,result)->{
                if (pending!=null) { result.error("busy","请先完成上一次操作",null); return; }
                SharedPreferences p=Reminder.prefs(this);
                try {
                    switch(call.method) {
                        case "launcherIcon": result.success(new LauncherIcons(this).current());return;
                        case "changeIcon": result.success(new LauncherIcons(this).select(call.argument("name")));return;
                        case "widgets":
                            startActivity(new Intent(this, WidgetPreviewActivity.class)
                                .putExtra("lang",call.<String>argument("lang")));
                            result.success(null);return;
                        case "lunarMonth":
                            result.success(lunarMonth(call.argument("year"),call.argument("month")));return;
                        case "periodicStatus":result.success(ScheduledBackup.state(this));return;
                        case "periodicConfigure":
                            backupDays=call.argument("days");
                            if(backupDays==0){ScheduledBackup.configure(this,null,0);result.success(true);return;}
                            BackupFile.period(backupDays);
                            pending=result;
                            startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                                    .putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                                            |Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION|Intent.FLAG_GRANT_PREFIX_URI_PERMISSION),TREE);
                            return;
                        case "periodicNow":
                            pending=result;
                            new Thread(()->{
                                boolean ok=ScheduledBackup.save(this);
                                runOnUiThread(()->done(ok,null));
                            }).start();
                            return;
                        case "clearCache":
                            int removed=0;
                            for(File temp:Arrays.asList(staging(),csvFile(),backupFile())){
                                if(temp.isFile()){
                                    if(!temp.delete())throw new IOException();
                                    removed++;
                                }
                            }
                            result.success(removed);return;
                        case "csvPath":result.success(csvFile().getAbsolutePath());return;
                        case "readCsv":
                            pending=result;
                            startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
                                    .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                                    .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                    .putExtra(Intent.EXTRA_MIME_TYPES,new String[]{"text/*","application/csv","application/vnd.ms-excel","application/octet-stream"}), READ_CSV);
                            return;
                        case "writeCsv":
                            pending=result;
                            startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT)
                                    .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                                    .setType("text/csv").putExtra(Intent.EXTRA_TITLE,call.<String>argument("name")),WRITE_CSV);
                            return;
                        case "backupPaths":
                            result.success(Arrays.asList(new File(getFilesDir(),"images").getAbsolutePath(),
                                    backupFile().getAbsolutePath())); return;
                        case "writeBackup": case "readBackup":
                            boolean write="writeBackup".equals(call.method);
                            Intent doc=new Intent(write?Intent.ACTION_CREATE_DOCUMENT:Intent.ACTION_OPEN_DOCUMENT)
                                    .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                                    .setType(write?"application/octet-stream":"*/*");
                            if(write)doc.putExtra(Intent.EXTRA_TITLE,"保质期-"+System.currentTimeMillis()+".bzq");
                            pending=result;
                            startActivityForResult(doc,write?WRITE_BACKUP:READ_BACKUP);return;
                        case "settings":
                            Map<String,Object> m=new HashMap<>();
                            m.put("allowed",Reminder.allowed(this));
                            m.put("enabled",p.getBoolean("reminder_enabled",false));
                            m.put("hour",p.getInt("reminder_hour",9));
                            m.put("minute",p.getInt("reminder_minute",0));
                            m.put("lead",p.getInt("impending_days",7));
                            m.put("imageCount",ProductImages.count(this));
                            m.put("version",getPackageManager().getPackageInfo(getPackageName(),0).versionName);
                            result.success(m); return;
                        case "schedule":
                            p.edit().putBoolean("reminder_enabled",Boolean.TRUE.equals(call.argument("enabled")))
                                .putInt("reminder_hour",call.<Integer>argument("hour"))
                                .putInt("reminder_minute",call.<Integer>argument("minute")).apply();
                            Reminder.schedule(this); result.success(null); return;
                        case "test": Reminder.send(this,true); result.success(null); return;
                        case "system":
                            startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE,getPackageName()));
                            result.success(null); return;
                        case "permission":
                            if(Build.VERSION.SDK_INT>=33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED){
                                pending=result;requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},NOTICE);
                            } else result.success(Reminder.allowed(this));
                            return;
                        case "pick": case "readCode":
                            pending=result;
                            startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("image/*")
                                .putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                                .addCategory(Intent.CATEGORY_OPENABLE), call.method.equals("pick")?PICK:READ_CODE);return;
                        case "camera": case "scan":
                            pending=result;
                            int code=call.method.equals("scan")?SCAN:PHOTO;
                            scanBeep=code==SCAN&&Boolean.TRUE.equals(call.argument("beep"));
                            if(checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED)
                                requestPermissions(new String[]{Manifest.permission.CAMERA},code);
                            else launch(code);
                            return;
                        default: result.notImplemented();
                    }
                } catch(Exception e){ pending=null;result.error("device","设备操作失败，请检查权限或应用支持",null); }
            });
    }
    private void launch(int code) {
        if(code==SCAN){
            ScanOptions o=new ScanOptions().setBeepEnabled(scanBeep).setOrientationLocked(false)
                .setPrompt("将条码置于取景框内").setDesiredBarcodeFormats(ScanOptions.ALL_CODE_TYPES);
            startActivityForResult(o.createScanIntent(this),SCAN);
        } else {
            File f=staging();
            if(f.exists() && !f.delete()) throw new IllegalStateException("相机缓存不可写");
            Uri uri=FileProvider.getUriForFile(this,getPackageName()+".photos",f);
            startActivityForResult(new Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT,uri)
                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION|Intent.FLAG_GRANT_READ_URI_PERMISSION),PHOTO);
        }
    }
    private void done(Object value,String error){
        MethodChannel.Result r=pending; pending=null;
        if(r==null)return;
        if(error==null) r.success(value); else r.error("device",error,null);
    }
    @Override public void onRequestPermissionsResult(int code,String[] perms,int[] grants) {
        super.onRequestPermissionsResult(code,perms,grants);
        if(pending==null)return;
        if(code==NOTICE)done(Reminder.allowed(this),null);
        else if(code==PHOTO||code==SCAN){
            if(grants.length==0||grants[0]!=PackageManager.PERMISSION_GRANTED)done(null,"相机权限未开启，请在系统设置中允许");
            else try{launch(code);}catch(Exception e){done(null,"未找到可用相机");}
        }
    }
    @Override protected void onActivityResult(int code,int status,Intent data){
        super.onActivityResult(code,status,data);
        if(code==TREE){
            if(pending==null||status!=RESULT_OK||data==null||data.getData()==null){done(null,null);return;}
            try { ScheduledBackup.configure(this,data.getData(),backupDays); done(true,null); }
            catch(Exception e){done(null,"无法保存目录授权或安排任务，请重新选择本机目录");}
            return;
        }
        if(code==READ_CSV){
            Uri source = data==null ? null : data.getData();
            if(pending==null||status!=RESULT_OK||source==null){done(null,null);return;}
            new Thread(()->{
                try(InputStream in=getContentResolver().openInputStream(source)){
                    String csv=CsvImport.read(in);
                    runOnUiThread(()->done(csv,null));
                }catch(Exception | OutOfMemoryError e){
                    runOnUiThread(()->done(null,"请检查 CSV 文件权限、大小（最多 16 MB）和编码（UTF-8 或 GBK）"));
                }
            }).start();
            return;
        }
        if(code==WRITE_BACKUP||code==READ_BACKUP||code==WRITE_CSV){
            Uri document=data==null?null:data.getData();
            if(pending==null||status!=RESULT_OK||document==null){done(null,null);return;}
            new Thread(()->{
                boolean write=code!=READ_BACKUP;
                try{
                    try(InputStream in=write?new FileInputStream(code==WRITE_CSV?csvFile():backupFile()):getContentResolver().openInputStream(document);
                        OutputStream out=write?getContentResolver().openOutputStream(document,"wt"):new FileOutputStream(backupFile())){
                        if(in==null||out==null)throw new IOException();
                        byte[] block=new byte[65536];
                        int n;
                        while((n=in.read(block))!=-1){
                            if(!write&&getCacheDir().getUsableSpace()<n+16777216L)throw new IOException();
                            out.write(block,0,n);
                        }
                        out.flush();
                    }
                    runOnUiThread(()->done(true,null));
                }catch(Exception e){runOnUiThread(()->done(null,"文件读写失败，请检查存储空间和目录权限"));}
            }).start();
            return;
        }
        if(code!=PHOTO && code!=PICK && code!=SCAN && code!=READ_CODE)return;
        if(pending==null||status!=RESULT_OK){
            if(code==PHOTO)staging().delete();
            done(null,null);return;
        }
        if(code==SCAN){done(data==null?null:data.getStringExtra("SCAN_RESULT"),null);return;}
        Uri uri=code==PHOTO?Uri.fromFile(staging()):data==null?null:data.getData();
        new Thread(()->{
            try {
                String value=code==READ_CODE?ProductImages.readCode(this,uri):ProductImages.compress(this,uri);
                runOnUiThread(()->done(value,null));
            } catch(com.google.zxing.NotFoundException e){
                runOnUiThread(()->done(null,"未识别到条码，请选用清晰的条码图片"));
            } catch(Exception|OutOfMemoryError e){runOnUiThread(()->done(null,"无法读取图片，请换一张重试"));}
            finally {if(code==PHOTO)staging().delete();}
        }).start();
    }
}
