import 'package:expiry/domain.dart';
import 'package:expiry/main.dart';
import 'package:expiry/inventory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    stock = await demo.fixture();
    await stock.save(demo.milk, demo.stock(7, 4));
    await stock.change(1, '开封', {1: 500 * scale});
    await stock.change(1, '消耗', {2: 150 * scale, 3: 100 * scale});
  });
  tearDown(() async {
    await stock.db.close();
    stock.dispose();
  });
  Future<void> begin(WidgetTester t) async {
    t.view.physicalSize = const Size(320, 790);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(const ExpiryApp());
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.pumpAndSettle();
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  testWidgets('S3-26 展开定向消耗、超量和取消不写流水', (t) async {
    await begin(t);
    expect(find.text('未开封 5 盒｜已开封 2 盒，共剩 250 ml'), findsOneWidget);
    await tap(t, find.byTooltip('展开批次'));
    await tap(t, find.text('消耗'));
    expect(find.textContaining('当前库存'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, '1000');
    await t.pumpAndSettle();
    expect(find.textContaining('可用库存不足'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(await t.runAsync(() async => (await stock.history(1)).length), 3);
  });
  testWidgets('S3-26 画廊奇数尾项可进入，恢复默认不改库存', (t) async {
    await t.runAsync(() async {
      await stock.save({'name': '梨'}, {'qty': scale});
      await stock.save({'name': '末项无期限'}, {'qty': scale});
      await stock.saveSetting('cards', {'样式': '画廊', '剩余比例': '显示'});
    });
    await begin(t);
    await tap(t, find.text('末项无期限'));
    expect(find.byType(Details), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, find.text('画廊'));
    await tap(t, find.text('恢复默认'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('详情'), findsOneWidget);
    expect(stock.lots.length, 5);
  });
  testWidgets('S3-26 手调总量不合、恢复推荐不更改偏好', (t) async {
    t.view.physicalSize = const Size(430, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(MaterialApp(
        home: MovementPage(stock.product(1), '消耗', stock.batches(1))));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).at(1), '0');
    await tap(t, find.text('确认消耗'));
    expect(find.text('分配合计与消耗数量不一致'), findsOneWidget);
    await tap(t, find.text('恢复推荐'));
    expect(find.text('100'), findsOneWidget);
    expect(stock.priority, priorities);
    await tap(t, find.text('确认消耗'));
    expect(stock.lots.where((l) => l['qty'] == 0).length, 2);
  });
}
