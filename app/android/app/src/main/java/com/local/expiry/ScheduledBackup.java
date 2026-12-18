package com.local.expiry;

import android.app.job.*;
import android.content.*;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.util.JsonWriter;
import org.json.JSONArray;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.concurrent.atomic.AtomicBoolean;

/** 任务与目录授权仅保存在本机。关闭后不会再在原目录创建文件。 */
public final class ScheduledBackup extends JobService {
    private static final int ID=8701;
    private static final int ACCESS=Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
    private static final String[] TABLES={"space","rule","pref","setting","node","saved","product","lot","movement",
            "boundary","crossing","audit","counted","daily_stat"};
    private static final AtomicBoolean writing=new AtomicBoolean();
    private volatile Thread worker;

    private static SharedPreferences prefs(Context c){return c.getSharedPreferences("local_backup",MODE_PRIVATE);}
    private static String location(Context c){return prefs(c).getString("tree","");}
    private static void release(Context c,String old){
        if (old.isEmpty()) return;
        try { c.getContentResolver().releasePersistableUriPermission(Uri.parse(old), ACCESS); }
        catch (SecurityException ignored) { /* 用户已撤销目录权限 */ }
    }
    static Map<String,Object> state(Context c){
        SharedPreferences p=prefs(c);
        String tree=location(c);
        Map<String,Object> m=new HashMap<>();
        m.put("days",p.getInt("days",0));
        m.put("last",p.getLong("last",0));
        m.put("error",p.getString("error",""));
        m.put("folder",tree.isEmpty()?"":DocumentsContract.getTreeDocumentId(Uri.parse(tree)));
        m.put("scheduled",c.getSystemService(JobScheduler.class).getPendingJob(ID)!=null);
        m.put("valid",c.getContentResolver().getPersistedUriPermissions().stream().anyMatch(g->
                g.getUri().toString().equals(tree)&&g.isReadPermission()&&g.isWritePermission()));
        return m;
    }
    static synchronized void configure(Context c,Uri uri,int days) throws Exception {
        String old=location(c);
        JobScheduler jobs=c.getSystemService(JobScheduler.class);
        if(days==0){
            if(!prefs(c).edit().clear().commit()) throw new IOException();
            jobs.cancel(ID);
            release(c,old);
            return;
        }
        long interval=BackupFile.period(days);
        if(uri==null||!DocumentsContract.isTreeUri(uri)) throw new IOException();
        String path=uri.toString();
        c.getContentResolver().takePersistableUriPermission(uri,ACCESS);
        try {
            JobInfo task=new JobInfo.Builder(ID,new ComponentName(c,ScheduledBackup.class))
                    .setPeriodic(interval).setPersisted(true).build();
            if(jobs.schedule(task)!=JobScheduler.RESULT_SUCCESS) throw new IOException();
            SharedPreferences.Editor edit=prefs(c).edit().putString("tree",path).putInt("days",days).remove("error");
            if(!path.equals(old))edit.remove("last");
            if(!edit.commit()){jobs.cancel(ID);throw new IOException();}
        } catch(Exception e) {
            if(!path.equals(old))release(c,path);
            throw e;
        }
        if(!path.equals(old))release(c,old);
    }
    private static void snapshot(Context c,File metadata,List<File> photos)throws Exception{
        File images=new File(c.getFilesDir(),"images").getCanonicalFile();
        try(SQLiteDatabase db=SQLiteDatabase.openDatabase(c.getDatabasePath("expiry.db").getPath(),null,SQLiteDatabase.OPEN_READWRITE);
            JsonWriter writer=new JsonWriter(new OutputStreamWriter(new FileOutputStream(metadata),StandardCharsets.UTF_8))){
            db.beginTransactionNonExclusive();
            try {
                if(db.getVersion()!=7)throw new IOException("请先打开应用完成升级");
                writer.beginObject();
                for(String table:TABLES){
                    writer.name(table).beginArray();
                    try(Cursor rows=db.query(table,null,null,null,null,null,null)){
                        while(rows.moveToNext()){
                            if(Thread.currentThread().isInterrupted())throw new InterruptedIOException();
                            writer.beginObject();
                            for(int i=0;i<rows.getColumnCount();i++){
                                String key=rows.getColumnName(i);
                                writer.name(key);
                                if("product".equals(table)&&"photos".equals(key)){
                                    JSONArray list=new JSONArray(rows.getString(i));
                                    JSONArray indices=new JSONArray();
                                    for(int n=0;n<list.length();n++){
                                        File file=new File(list.getString(n)).getCanonicalFile();
                                        if(!images.equals(file.getParentFile())||!file.getName().matches("product-[a-zA-Z0-9_-]+\\.jpg"))
                                            throw new IOException("图片路径无效");
                                        indices.put(photos.size());photos.add(file);
                                    }
                                    writer.value(indices.toString());
                                }else if(rows.isNull(i))writer.nullValue();
                                else if(rows.getType(i)==Cursor.FIELD_TYPE_INTEGER)writer.value(rows.getLong(i));
                                else if(rows.getType(i)==Cursor.FIELD_TYPE_STRING)writer.value(rows.getString(i));
                                else throw new IOException("数据库字段类型异常");
                            }
                            writer.endObject();
                        }
                    }
                    writer.endArray();
                }
                writer.endObject();
                db.setTransactionSuccessful();
            } finally {db.endTransaction();}
        }
    }
    static boolean save(Context c){
        if(!writing.compareAndSet(false,true))return false;
        File metadata=new File(c.getCacheDir(),"periodic-meta.tmp");
        ContentResolver resolver=c.getContentResolver();
        Uri created=null;
        String path=location(c);
        try {
            if(path.isEmpty())return false;
            List<File> photos=new ArrayList<>();
            snapshot(c,metadata,photos);
            Uri tree=Uri.parse(path);
            Uri dir=DocumentsContract.buildDocumentUriUsingTree(tree,DocumentsContract.getTreeDocumentId(tree));
            String stamp=LocalDateTime.now().format(DateTimeFormatter.ofPattern("yyyyMMdd_HHmmss_SSS",Locale.ROOT));
            if(!path.equals(location(c)))return false;
            created=DocumentsContract.createDocument(resolver,dir,"application/octet-stream","baozhiqi_"+stamp+".bzq");
            if(created==null)throw new IOException();
            byte[] expected;
            try(OutputStream out=new BufferedOutputStream(resolver.openOutputStream(created,"w"))){
                expected=BackupFile.write(metadata,photos,out);
            }
            try(InputStream in=resolver.openInputStream(created)){
                if(!MessageDigest.isEqual(expected,BackupFile.digest(in)))throw new IOException("文件校验失败");
            }
            synchronized(ScheduledBackup.class){
                if(!path.equals(location(c)))return false;
                if(!prefs(c).edit().putLong("last",System.currentTimeMillis()).remove("error").commit())throw new IOException();
                created=null;
            }
            return true;
        }catch(Exception e){
            synchronized(ScheduledBackup.class){
                if(!path.isEmpty()&&path.equals(location(c)))prefs(c).edit().putString("error","上次备份未完成，请检查目录授权、剩余空间与原图").apply();
            }
            return false;
        }finally{
            if(created!=null)try{DocumentsContract.deleteDocument(resolver,created);}catch(Exception ignored){ /* 仅清理本次未完成的文件 */ }
            if(metadata.exists()&&!metadata.delete())metadata.deleteOnExit();
            writing.set(false);
        }
    }
    @Override public boolean onStartJob(JobParameters params){
        worker=new Thread(()->{
            save(this);
            if(!Thread.currentThread().isInterrupted())jobFinished(params,false);
        });
        worker.start();return true;
    }
    @Override public boolean onStopJob(JobParameters params){
        Thread active=worker;
        if(active!=null)active.interrupt();
        return !location(this).isEmpty();
    }
}
