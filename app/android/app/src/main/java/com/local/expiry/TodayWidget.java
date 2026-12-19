package com.local.expiry;

import android.app.*;
import android.appwidget.*;
import android.content.*;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.widget.RemoteViews;
import org.json.JSONArray;
import java.time.*;
import java.util.*;

public class TodayWidget extends AppWidgetProvider {
    private static final int[] LINES={R.id.widget_line0,R.id.widget_line1,R.id.widget_line2};
    private static final int[] COUNTS={R.id.widget_active,R.id.widget_near,R.id.widget_expired,R.id.widget_archived};
    private static final String[] LABELS={"在用","临期","已过期","已归档"};
    private static final String REFRESH="com.local.expiry.widget.REFRESH";
    static final String OPEN="com.local.expiry.widget.OPEN";
    static SharedPreferences prefs(Context c){return c.getSharedPreferences("widget_scopes",Context.MODE_PRIVATE);}
    static SQLiteDatabase open(Context c){
        return SQLiteDatabase.openDatabase(c.getDatabasePath("expiry.db").getPath(),null,SQLiteDatabase.OPEN_READONLY);
    }
    static class Node {
        final String name,kind; final int parent;
        Node(Cursor row){name=row.getString(1);kind=row.getString(2);parent=row.getInt(3);}
    }
    static Map<Integer,Node> choices(SQLiteDatabase db){
        Map<Integer,Node> nodes=new LinkedHashMap<>();
        try(Cursor rows=db.rawQuery("SELECT id,name,kind,parent FROM node WHERE space=(SELECT v FROM pref WHERE k='activeSpace') ORDER BY kind,position,id",null)){
            while(rows.moveToNext())nodes.put(rows.getInt(0),new Node(rows));
        }
        return nodes;
    }
    static String path(Map<Integer,Node> nodes,int id){
        List<String> parts=new ArrayList<>();
        for(int n=0;n<5&&nodes.containsKey(id);n++){
            Node node=nodes.get(id);
            parts.add(node.name);id=node.parent;
        }
        Collections.reverse(parts);
        return String.join("/",parts);
    }
    private static boolean belongs(Map<Integer,Node> nodes,int id,int parent){
        for(int n=0;n<5&&nodes.containsKey(id);n++){
            if(id==parent)return true;
            id=nodes.get(id).parent;
        }
        return false;
    }
    private static boolean matches(Cursor row,int id,Map<Integer,Node> nodes)throws Exception{
        if(id==0)return true;
        if(!nodes.containsKey(id))return false;
        if(belongs(nodes,row.getInt(7),id)||belongs(nodes,row.getInt(8),id))return true;
        JSONArray tags=new JSONArray(row.getString(9));
        for(int i=0;i<tags.length();i++)if(belongs(nodes,tags.getInt(i),id))return true;
        return false;
    }
    private static PendingIntent link(Context c,int id,int index,long space,String state,int scope,long lot){
        Intent event=new Intent(c,MainActivity.class).setAction(OPEN)
                // 旧 PendingIntent 的 UPDATE_CURRENT 只更新附加参数，升级后需换身份才能应用 CLEAR_TOP。
                .addCategory("com.local.expiry.widget.REUSE")
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra("space",space).putExtra("state",state).putExtra("node",scope).putExtra("lot",lot);
        return PendingIntent.getActivity(c,16*id+index+1024,event,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
    }
    static RemoteViews views(Context c,int id,boolean small,WidgetData data,int scope,String title,String error){
        RemoteViews views=new RemoteViews(c.getPackageName(),small?R.layout.widget_outline:R.layout.widget_today);
        views.setOnClickPendingIntent(R.id.widget_root,link(c,id,0,data.space,"在用",scope,0));
        views.setTextViewText(R.id.widget_title,error!=null?error:small?data.label(data.empty()?"还没有记录":"库存概览"):
                data.text("今日","今日","Today")+" · "+data.date+title);
        if(small){
            int[] values={data.active.size(),data.near.size(),data.expired.size(),data.archived.size()};
            for(int n=0;n<4;n++){
                views.setTextViewText(COUNTS[n],data.label(LABELS[n])+"   "+(error==null?values[n]:"—"));
                views.setOnClickPendingIntent(COUNTS[n],link(c,id,n+1,data.space,LABELS[n],0,0));
            }
        }else{
            views.setTextViewText(R.id.widget_summary,error==null?data.summary():"请打开保质期管家检查");
            for(int n=0;n<3;n++){
                boolean found=n<data.lots.size()&&error==null;
                views.setTextViewText(LINES[n],found?data.titles.get(n):"");
                views.setOnClickPendingIntent(LINES[n],link(c,id,n+1,data.space,"在用",scope,found?data.lots.get(n):0));
            }
        }
        return views;
    }
    private static void render(Context c,int id,boolean small,WidgetData data,int scope,String title,String error){
        AppWidgetManager.getInstance(c).updateAppWidget(id,views(c,id,small,data,scope,title,error));
    }
    static void load(SQLiteDatabase db, Map<Integer,Node> nodes, Map<Integer,WidgetData> cache) throws Exception {
        String lang=language(db);
        long space=android.database.DatabaseUtils.longForQuery(db,"SELECT v FROM pref WHERE k='activeSpace'",null);
        for(WidgetData data:cache.values()){data.language=lang;data.space=space;}
        String query="SELECT l.id,CASE WHEN l.origin=0 THEN l.id ELSE l.origin END,p.name,l.qty,l.expiry,l.expiryTime,l.critical,l.folder,l.location,l.tags "+
                "FROM lot l JOIN product p ON p.id=l.pid WHERE l.deletedAt=0 AND l.space=? "+
                "ORDER BY l.expiry='',l.expiry,l.expiryTime='',l.expiryTime,l.id";
        try(Cursor rows=db.rawQuery(query,new String[]{Long.toString(space)})){
            while(rows.moveToNext()){
                for(Map.Entry<Integer,WidgetData> entry:cache.entrySet())if(matches(rows,entry.getKey(),nodes)){
                    entry.getValue().row(rows.getLong(0),rows.getLong(1),rows.getString(2),rows.getLong(3),
                            rows.getString(4),rows.getString(5),rows.getString(6));
                }
            }
        }
    }
    static String language(SQLiteDatabase db){
        try(Cursor r=db.rawQuery("SELECT v FROM setting WHERE k='语言'",null)){
            return r.moveToFirst()?r.getString(0).replace("\"",""):"";
        }
    }
    static synchronized void refresh(Context c){
        AppWidgetManager manager=AppWidgetManager.getInstance(c);
        int[] large=manager.getAppWidgetIds(new ComponentName(c,TodayWidget.class));
        int[] small=manager.getAppWidgetIds(new ComponentName(c,OutlineWidget.class));
        AlarmManager alarms=c.getSystemService(AlarmManager.class);
        PendingIntent timer=PendingIntent.getBroadcast(c,8702,new Intent(c,TodayWidget.class).setAction(REFRESH),
                PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
        if(large.length+small.length==0){alarms.cancel(timer);return;}
        LocalDateTime now=LocalDateTime.now(),next=now.toLocalDate().plusDays(1).atStartOfDay();
        Map<Integer,WidgetData> cache=new HashMap<>();
        cache.put(0,new WidgetData(now));
        for(int id:large)cache.putIfAbsent(prefs(c).getInt("node"+id,0),new WidgetData(now));
        try(SQLiteDatabase db=open(c)){
            Map<Integer,Node> nodes=choices(db);
            load(db,nodes,cache);
            for(int id:large){
                int scope=prefs(c).getInt("node"+id,0);
                render(c,id,false,cache.getOrDefault(scope,new WidgetData(now)),scope,
                        scope==0?"":" · "+path(nodes,scope),scope!=0&&!nodes.containsKey(scope)?"范围已失效":null);
            }
            for(int id:small)render(c,id,true,cache.get(0),0,"",null);
            next=cache.get(0).next;
        }catch(Exception e){
            for(int id:large)render(c,id,false,new WidgetData(now),0,"","请打开应用");
            for(int id:small)render(c,id,true,new WidgetData(now),0,"","请打开应用");
            next=now.plusMinutes(30);
        }
        alarms.set(AlarmManager.RTC,next.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),timer);
    }
    @Override public void onReceive(Context c,Intent intent){
        String action=intent.getAction();
        if(AppWidgetManager.ACTION_APPWIDGET_DELETED.equals(action)){
            int id=intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,0);
            prefs(c).edit().remove("node"+id).apply();
        }
        PendingResult token=goAsync();
        new Thread(()->{try{refresh(c);}finally{token.finish();}}).start();
    }
}
