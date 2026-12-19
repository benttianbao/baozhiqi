package com.local.expiry;

import java.time.*;
import java.time.temporal.ChronoUnit;
import java.util.*;

/** SQL 已按截止日期、时分、记录号排序。分份按所属批次在各个状态内去重。 */
final class WidgetData {
    final Set<Long> active=new HashSet<>(),near=new HashSet<>(),expired=new HashSet<>(),
            today=new HashSet<>(),archived=new HashSet<>();
    final List<String> titles=new ArrayList<>();
    final List<Long> lots=new ArrayList<>();
    final LocalDate date;
    final LocalTime time;
    long space;
    String language="";
    String text(String cn,String tw,String en){
        return "English".equals(language)?en:"繁體中文".equals(language)?tw:cn;
    }
    String label(String key){
        switch(key){
            case "在用":return text(key,key,"Active");
            case "临期":return text(key,"臨期","Due soon");
            case "已过期":return text(key,"已過期","Expired");
            case "已归档":return text(key,"已歸檔","Archived");
            case "今天到期":return text(key,key,"Due today");
            case "库存概览":return text(key,"庫存概覽","Overview");
            case "还没有记录":return text(key,"還沒有記錄","No records");
            case "文件夹":return text(key,"資料夾","Folder");
            case "位置":return text(key,key,"Location");
            case "标签":return text(key,"標籤","Tags");
            default:return key;
        }
    }
    LocalDateTime next;
    WidgetData(LocalDateTime now){
        date=now.toLocalDate();time=now.toLocalTime();
        next=date.plusDays(1).atStartOfDay();
    }
    void row(long lot,long batch,String name,long qty,String expiry,String minute,String critical){
        if(qty==0){archived.add(batch);return;}
        boolean first=active.add(batch);
        String detail=text("无到期日","無到期日","No expiry");
        if(!expiry.isEmpty()){
            LocalDate end=LocalDate.parse(expiry);
            long days=ChronoUnit.DAYS.between(date,end);
            boolean late=days<0;
            if(days==0){
                today.add(batch);
                if(!minute.isEmpty()){
                    LocalTime at=LocalTime.parse(minute);
                    late=!time.isBefore(at);
                    if(!late&&date.atTime(at).isBefore(next))
                        next=date.atTime(at);
                }
            }
            if(late)expired.add(batch);
            else if(!critical.isEmpty() && !date.isBefore(LocalDate.parse(critical)))near.add(batch);
            detail=days==0?label(late?"已过期":"今天到期")+" "+minute:
                    (days<0?label("已过期"):text("剩","剩","Left"))+" "+Math.abs(days)+text(" 天"," 天"," d");
        }
        if(first&&lots.size()<3){
            String shortName=name.codePointCount(0,name.length())>14?name.substring(0,name.offsetByCodePoints(0,13))+"…":name;
            titles.add(shortName+" · "+detail.trim());lots.add(lot);
        }
    }
    boolean empty(){return active.isEmpty()&&archived.isEmpty();}
    String summary(){return empty()?label("还没有记录"):label("临期")+" "+near.size()+" · "+label("已过期")+" "+expired.size()+" · "+label("今天到期")+" "+today.size();}
}
