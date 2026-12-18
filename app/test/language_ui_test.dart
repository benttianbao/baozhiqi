import 'package:expiry/main.dart';
import 'package:expiry/inventory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('S3-31 英文单复数、未知语言和含小数的边界', () {
    expect(translated('剩余 1 天 · 1 批 · 1 盒', 'English'),
        'Remaining 1 day · 1 batch · 1 box');
    expect(translated('11 天 · 2 批 · 0.1 盒', 'English'),
        '11 days · 2 batches · 0.1 boxes');
    expect(translated('继续扫码调整', 'English'), 'Scan next adjustment');
    expect(translated('+1盒 · 2盒 · 24小时', 'English'),
        '+1 box · 2 boxes · 24 hours');
    expect(translated('临期 1 批', '繁體中文'), '臨期 1 批');
    expect(translated('未知词条', 'English'), '未知词条');
    expect(translated('临期', 'unsupported'), '临期');
  });
  String? result;
  bool denied = false;
  final calls = <String>[];
  setUp(() async {
    stock = await demo.fixture();
    calls.clear();
    denied = false;
    result = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async {
      calls.add(call.method);
      if (denied) throw PlatformException(code: 'denied', message: '设备操作失败');
      if (call.method == 'launcherIcon') return '经典时钟';
      if (call.method == 'changeIcon') return call.arguments['name'];
      return result;
    });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, null);
    await stock.db.close();
  });

  Future<void> start(WidgetTester t, {Widget? page}) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(() => t.view.resetPhysicalSize());
    addTearDown(() => t.view.resetDevicePixelRatio());
    await t.pumpWidget(page == null
        ? const ExpiryApp()
        : MaterialApp(home: Scaffold(body: page)));
    await t.pumpAndSettle();
  }

  for (final language in ['简体中文', '繁體中文', 'English']) {
    testWidgets('S3-31 $language 320dp 大字号表单、统计和日历保留原始商品名', (t) async {
      await t.runAsync(() async {
        await stock.saveSetting('语言', language);
        await stock.saveSetting('字号', '特大');
        await stock.save({...demo.milk, 'name': '保存'}, demo.stock(2, 5));
      });
      await start(t);
      expect(find.text('保存'), findsOneWidget);
      for (final label in ['日历', '统计', '我的', '首页']) {
        await t.tap(find.text(ui(label)).last);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
      await t.longPress(find.byTooltip(ui('添加记录')));
      await t.pumpAndSettle();
      expect(find.byType(EditPage), findsOneWidget);
      expect(t.takeException(), isNull);
      expect(stock.products.single['name'], '保存');
    });
  }
  testWidgets('S3-31 图标取消、切换、失败保留原状态', (t) async {
    await start(t, page: const LauncherTile());
    await t.tap(find.text('应用图标'));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(calls, ['launcherIcon']);
    await t.tap(find.text('应用图标'));
    await t.pumpAndSettle();
    await t.tap(find.text('海蓝日历'));
    await t.pumpAndSettle();
    expect(find.text('海蓝日历'), findsOneWidget);
    denied = true;
    await t.tap(find.text('应用图标'));
    await t.pumpAndSettle();
    await t.tap(find.text('经典时钟'));
    await t.pumpAndSettle();
    expect(find.text('海蓝日历'), findsOneWidget);
  });
  testWidgets('S3-25 图片搜索和相机共用查询，不写库存', (t) async {
    await start(t);
    await t.tap(find.byTooltip('搜索'));
    await t.pumpAndSettle();
    for (final source in ['从图片识别条码', '扫码搜索']) {
      result = '  6942209666097  ';
      await t.tap(find.byTooltip(source));
      await t.pumpAndSettle();
      expect(find.text('6942209666097'), findsWidgets);
    }
    expect(calls, containsAllInOrder(['readCode', 'scan']));
    expect(stock.lots, isEmpty);
  });
  testWidgets('S3-25 连续扫码取消、空白、读取失败和未知码均不改库存', (t) async {
    await start(t, page: const ScanPage());
    for (final value in [null, '   ', '123']) {
      result = value;
      await t.tap(find.text('从图片识别条码'));
      await t.pumpAndSettle();
      if (value == '123') {
        await t.tap(find.text('取消'));
        await t.pumpAndSettle();
      }
      expect(find.text('本次已提交 0 笔'), findsOneWidget);
    }
    denied = true;
    await t.tap(find.text('从图片识别条码'));
    await t.pumpAndSettle();
    expect(find.text('设备操作失败'), findsOneWidget);
    expect(stock.lots, isEmpty);
  });
}
