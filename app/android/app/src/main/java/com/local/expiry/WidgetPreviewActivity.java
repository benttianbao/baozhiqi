package com.local.expiry;

import android.app.Activity;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.database.sqlite.SQLiteDatabase;
import android.os.Bundle;
import android.widget.*;
import java.time.LocalDateTime;
import java.util.Collections;

/** 与桌面共用真实 RemoteViews、批次查询和点击入口，不申请绑定权限。 */
public final class WidgetPreviewActivity extends Activity {
    private LinearLayout body;
    private String lang;
    private String text(String cn,String tw,String en){
        return "English".equals(lang)?en:"繁體中文".equals(lang)?tw:cn;
    }
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        lang=getIntent().getStringExtra("lang");
        body=new LinearLayout(this);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(dp(16),dp(16),dp(16),dp(16));
        ScrollView scroll=new ScrollView(this);
        scroll.addView(body);
        setContentView(scroll);
        Button back=new Button(this);
        back.setText(text("返回","返回","Back"));
        back.setOnClickListener(v->finish());
        body.addView(back);
        new Thread(()->{
            try(SQLiteDatabase db=TodayWidget.open(this)){
                WidgetData data=new WidgetData(LocalDateTime.now());
                TodayWidget.load(db,TodayWidget.choices(db),Collections.singletonMap(0,data));
                runOnUiThread(()->{
                    if(isFinishing()||isDestroyed())return;
                    add(data,false);
                    add(data,true);
                    note(text("点击预览可跳转。若桌面不支持直接添加，请在桌面小组件中选择。",
                              "點擊預覽可跳轉。若桌面不支援直接新增，請在桌面小工具中選擇。",
                              "Tap a preview to open it. If pinning is unavailable, use the home screen widget picker."));
                });
            } catch(Exception e) {
                runOnUiThread(()->note(text("读取失败，请重试","讀取失敗，請重試","Cannot load widgets. Try again.")));
            }
        }).start();
    }
    private void note(String message){
        TextView info=new TextView(this);
        info.setText(message);
        body.addView(info);
    }
    private void add(WidgetData data,boolean small){
        RemoteViews views=TodayWidget.views(this,small?-2:-1,small,data,0,"",null);
        body.addView(views.apply(this,body),-1,dp(164));
        Button pin=new Button(this);
        pin.setText(small?text("添加库存概览","新增庫存概覽","Add overview"):text("添加今日库存","新增今日庫存","Add today"));
        pin.setOnClickListener(v->{
            AppWidgetManager manager=AppWidgetManager.getInstance(this);
            ComponentName provider=new ComponentName(this,small?OutlineWidget.class:TodayWidget.class);
            try{
                if(manager.isRequestPinAppWidgetSupported() && manager.requestPinAppWidget(provider,null,null))return;
            }catch(IllegalStateException|SecurityException ignored){ /* 显示手动添加提示 */ }
            Toast.makeText(this,text("请从桌面小组件列表添加","請從桌面小工具清單新增","Use your home screen widget picker"),Toast.LENGTH_LONG).show();
        });
        body.addView(pin);
    }
}
