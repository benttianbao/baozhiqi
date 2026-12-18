import 'package:expiry/main.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/calendar_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    stock = await demo.fixture();
    await stock.save(demo.milk, {'qty': 500 * scale, 'original': today()});
  });
  tearDown(() async {
    await stock.db.close();
    stock.dispose();
  });
  Future<void> begin(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(340, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(MaterialApp(home: w));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.pumpAndSettle();
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  testWidgets('S3-28/29 小屏填写商品资料、购入费用并增加使用次数', (t) async {
    await begin(t, const Details(1, 1));
    await tap(t, find.text('编辑'));
    await tap(t, find.text('商品扩展资料'));
    for (final v in {
      '容量': '250 ml',
      '商品标价': '28',
      '商品详情': '早餐用',
      '购入总额': '20',
      '使用次数': '3'
    }.entries) {
      final field = find.widgetWithText(TextFormField, v.key);
      await t.ensureVisible(field);
      await t.enterText(field, v.value);
      await t.pumpAndSettle();
    }
    await tap(t, find.text('保存'));
    expect(stock.product(1)['capacity'], '250 ml');
    expect(stock.lots.single['original'], today());
    expect(stock.lots.single['expiry'], today());
    expect(stock.lots.single['purchaseQty'], 500 * scale);
    expect(find.text('库存价值 CNY 20.00'), findsOneWidget);
    expect(find.text('单次成本 6.67'), findsOneWidget);
    await tap(t, find.text('使用次数 +1'));
    expect(find.text('单次成本 5.00'), findsOneWidget);
    expect(stock.lots.single['qty'], 500 * scale);
  });

  testWidgets('S3-28 仅修改资料保留已有明确时刻，取消编辑不写流水', (t) async {
    await t.runAsync(() => stock.save(stock.product(1),
        {...stock.lots.single, 'precise': 1, 'originalTime': '15:28'}));
    final count = await t.runAsync(() async => (await stock.history(1)).length);
    await begin(t, const Details(1, 1));
    await tap(t, find.text('编辑'));
    await tap(t, find.byType(BackButton));
    expect(
        await t.runAsync(() async => (await stock.history(1)).length), count);
    await tap(t, find.text('编辑'));
    await tap(t, find.text('保存'));
    final lot = stock.lots.single;
    expect(lot['expiry'], today());
    expect(lot['expiryTime'], '15:28');
    expect(lot['auto'], 0);
  });

  testWidgets('S3-02/03 总览与流水下钻、趋势和未计价明细', (t) async {
    await t.runAsync(() => stock.change(1, '消耗', {1: 100 * scale}));
    await begin(t, const StatsPage());
    expect(find.textContaining('临期率'), findsOneWidget);
    await tap(t, find.text('库存趋势'));
    expect(find.textContaining('在用 2 · 临期 2'), findsOneWidget);
    await tap(t, find.text('消耗与丢弃'));
    await tap(t, find.text('查看全部流水'));
    expect(find.textContaining('-100 ml'), findsOneWidget);
    Navigator.of(t.element(find.textContaining('-100 ml'))).pop();
    await t.pumpAndSettle();
    await tap(t, find.text('价值'));
    expect(find.text('未计价 2 批'), findsOneWidget);
  });

  testWidgets('S3-09/10 归档、移入回收站、取消清空、恢复原归档和余量', (t) async {
    await t.runAsync(() => stock.change(1, '归档', {1: 500 * scale}));
    await begin(t, const ArchivePage());
    await tap(t, find.text('移入回收站'));
    await tap(t, find.widgetWithText(FilledButton, '移入回收站'));
    await tap(t, find.text('回收站'));
    await tap(t, find.text('清空回收站'));
    await tap(t, find.text('取消'));
    expect(stock.recycled.length, 1);
    await tap(t, find.text('恢复'));
    await tap(t, find.text('已归档'));
    await tap(t, find.text('恢复'));
    await tap(t, find.widgetWithText(FilledButton, '恢复'));
    expect(stock.lots.single['qty'], 500 * scale);
  });
  testWidgets('S3-01/30 月历当天、空月、回到今天、事件定位', (t) async {
    await begin(t, const CalendarPage());
    expect(find.text('到期 · 鲜牛奶'), findsOneWidget);
    await tap(t, find.byTooltip('下月'));
    expect(find.text('本月没有活动数据'), findsOneWidget);
    await tap(t, find.text('今天'));
    await tap(t, find.text('到期 · 鲜牛奶'));
    expect(find.byType(Details), findsOneWidget);
  });
  testWidgets('S3-16 计算回填与手动条码历史关联保留日期', (t) async {
    await begin(t, const Calculator());
    await tap(t, find.text('计算'));
    expect(stock.calculations.single['original'], shift(today(), 29));
    await tap(t, find.text('填入新记录'));
    await t.enterText(find.widgetWithText(TextFormField, '条码 / 店内码'), '001');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('鲜牛奶'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);
    expect(stock.lots.length, 1);
  });
}
