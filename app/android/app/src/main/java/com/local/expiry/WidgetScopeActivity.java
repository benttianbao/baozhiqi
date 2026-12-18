package com.local.expiry;

import android.app.*;
import android.appwidget.*;
import android.content.*;
import android.database.sqlite.SQLiteDatabase;
import android.os.Bundle;
import java.util.*;

public final class WidgetScopeActivity extends Activity {
    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        setResult(RESULT_CANCELED);
        int id=getIntent().getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,AppWidgetManager.INVALID_APPWIDGET_ID);
        AppWidgetProviderInfo info=AppWidgetManager.getInstance(this).getAppWidgetInfo(id);
        if(info==null||!new ComponentName(this,TodayWidget.class).equals(info.provider)){finish();return;}
        new Thread(()->{
            List<Integer> ids=new ArrayList<>();
            List<String> labels=new ArrayList<>();
            ids.add(0);labels.add("当前空间 · 全部");
            WidgetData data=new WidgetData(java.time.LocalDateTime.now());
            try(SQLiteDatabase db=TodayWidget.open(this)){
                data.language=TodayWidget.language(db);
                labels.set(0,data.text("当前空间 · 全部","目前空間 · 全部","Current space · All"));
                Map<Integer,TodayWidget.Node> nodes=TodayWidget.choices(db);
                for(Map.Entry<Integer,TodayWidget.Node> item:nodes.entrySet()){
                    ids.add(item.getKey());labels.add(data.label(item.getValue().kind)+" · "+TodayWidget.path(nodes,item.getKey()));
                }
            }catch(RuntimeException ignored){ /* 首次打开应用前允许添加全部范围 */ }
            runOnUiThread(()->{
                if(isFinishing()||isDestroyed())return;
                new AlertDialog.Builder(this).setTitle(data.text("今日库存 · 选择范围","今日庫存 · 選擇範圍","Today · Choose scope"))
                    .setItems(labels.toArray(new String[0]),(dialog,index)->{
                        TodayWidget.prefs(this).edit().putInt("node"+id,ids.get(index)).apply();
                        new Thread(()->TodayWidget.refresh(getApplicationContext())).start();
                        setResult(RESULT_OK,new Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,id));
                        finish();
                    }).setOnCancelListener(dialog->finish()).show();
            });
        }).start();
    }
}
