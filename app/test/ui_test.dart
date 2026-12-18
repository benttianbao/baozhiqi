import 'dart:io';
import 'dart:ui' as ui;
import 'package:expiry/main.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/inventory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;
import 'package:expiry/database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  bool enabled = false;
  const render = bool.fromEnvironment('RENDER');
  void screenTest(String name, WidgetTesterCallback fn) {
    testWidgets(name, (t) async {
      final old = debugDisableShadows;
      try {
        if (render) debugDisableShadows = false;
        await fn(t);
      } finally {
        debugDisableShadows = old;
      }
    });
  }

  setUpAll(() async {
    if (render) {
      for (final name in ['Ahem', 'Roboto']) {
        final loader = FontLoader(name)
          ..addFont(File('C:/Windows/Fonts/msyh.ttc')
              .readAsBytes()
              .then((b) => ByteData.view(b.buffer)));
        await loader.load();
      }
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  setUp(() async {
    stock = await demo.fixture();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (m) async {
      if (m.method == 'settings') {
        return {'hour': 9, 'minute': 0, 'enabled': enabled, 'allowed': true};
      }
      if (m.method == 'permission') return true;
      if (m.method == 'schedule') enabled = m.arguments['enabled'];
      if (m.method == 'scan') return '001';
      return null;
    });
  });
  tearDown(() async {
    await stock.db.close();
  });
  Future<void> start(WidgetTester t,
      {bool seed = true, double width = 360}) async {
    t.view.physicalSize = Size(width, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    if (seed) {
      await t.runAsync(() async {
        await stock.save(demo.milk, demo.stock(6, 2));
        await stock.save(stock.product(1), demo.stock(1, 30));
        await stock.save({
          ...productDefaults(),
          'name': '鲜榨橙汁',
          'units': '{"瓶":1}'
        }, {
          ...demo.stock(1, 1),
          'made': '',
          'qty': scale,
          'original': shift(today(), -3)
        });
        await stock.save(
            {...productDefaults(), 'name': '维生素 D3', 'units': '{"瓶":1}'},
            {...demo.stock(1, 45), 'qty': 2 * scale, 'place': '卧室抽屉'});
        await stock.save(
            {...productDefaults(), 'name': '未开封面膜', 'units': '{"片":1}'},
            {...lotDefaults(), 'qty': 3 * scale});
      });
    }
    await t.pumpWidget(const RepaintBoundary(
        key: ValueKey('full-screen'), child: ExpiryApp()));
    await t.pumpAndSettle();
  }

  Future<void> capture(WidgetTester t, String name) async {
    if (!render) return;
    final view = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('full-screen')));
    await t.runAsync(() async {
      final image = await view.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final folder =
          name.startsWith('stage3-') ? '../docs/验证/1.3.3' : '../screens';
      await Directory(folder).create(recursive: true);
      await File('$folder/$name.png').writeAsBytes(png!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target.first);
    await t.pumpAndSettle();
    await t.tap(target.first);
    await t.pumpAndSettle();
  }

  screenTest('S3-27 入口顺序和六宫格，浅色与深色显示', (t) async {
    await start(t);
    await capture(t, 'stage3-home');
    await tap(t, find.byTooltip('添加记录'));
    for (final item in ['手动添加', '扫码入库', '历史商品', '批量入库', '批量出库', '库存调整']) {
      expect(find.text(item), findsOneWidget);
    }
    await capture(t, 'stage3-actions');
    await tap(t, find.text('手动添加'));
    await capture(t, 'stage3-editor');
    await tap(t, find.text('生产日期'));
    await t.enterText(
        find.descendant(
            of: find.byType(BottomSheet), matching: find.byType(TextField)),
        '20280229');
    await t.pumpAndSettle();
    await capture(t, 'stage3-date');
    await tap(t, find.text('取消'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await stock.saveSetting('显示模式', '深色');
    });
    await t.pumpAndSettle();
    await capture(t, 'stage3-dark');
    await t.runAsync(() async {
      await stock.saveSetting('显示模式', '浅色');
    });
    await t.pumpAndSettle();
    final ctx = t.element(find.byType(Home));
    Navigator.of(ctx).push(
        MaterialPageRoute<void>(builder: (_) => CsvPage(() => stock.lots)));
    await t.pumpAndSettle();
    await tap(t, find.text('导出'));
    await capture(t, 'stage3-export');
    await tap(t, find.text('导入'));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            device,
            (m) async => m.method == 'readCsv'
                ? '名称,数量,单位,到期日期\n茶叶,2,袋,2027-01-15\n饼干,-1,盒,2026-12-31\n牛奶,1,瓶,2027-01-03'
                : null);
    await tap(t, find.text('选择 CSV 文件'));
    await capture(t, 'stage3-preview');
    expect(find.textContaining('查看 1 条失败原因'), findsOneWidget);
    expect(stock.lots, hasLength(5));
  });
  screenTest('S1-04 S1-24/25/26/29 列表、展开、检索和切换', (t) async {
    await start(t);
    expect(find.text('鲜牛奶'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    await capture(t, 'home');
    await tap(t, find.byTooltip('展开批次'));
    expect(find.text('批次 #1'), findsOneWidget);
    await tap(t, find.text('商品视图'));
    await tap(t, find.text('批次视图'));
    expect(find.text('鲜牛奶'), findsNWidgets(2));
    await tap(t, find.byTooltip('搜索'));
    await t.enterText(find.byType(TextField), '001');
    await t.pumpAndSettle();
    expect(find.text('鲜榨橙汁'), findsNothing);
    await tap(t, find.text('临期'));
    expect(find.text('鲜牛奶'), findsOneWidget);
  });
  screenTest('S1-27 S1-33 详情、扣减、撤销', (t) async {
    await start(t);
    await tap(t, find.text('鲜牛奶'));
    await capture(t, 'detail');
    await tap(t, find.text('消耗'));
    await capture(t, 'consume');
    await tap(t, find.text('确认消耗'));
    expect(stock.lots.first['qty'], 1250 * scale);
    await t.scrollUntilVisible(find.text('撤销'), 220,
        scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('撤销'));
    await t.pumpAndSettle();
    await tap(t, find.text('撤销'));
    await tap(t, find.text('确定'));
    expect(stock.lots.first['qty'], 1500 * scale);
  });
  screenTest('S1-28 新增记录与日期切换', (t) async {
    await start(t, seed: false, width: 320);
    await tap(t, find.byTooltip('添加记录'));
    await tap(t, find.text('手动添加'));
    await t.enterText(find.byType(TextFormField).first, '苹果');
    await t.pumpAndSettle();
    await capture(t, 'edit');
    await tap(t, find.text('直接指定到期日'));
    expect(find.text('原到期日'), findsOneWidget);
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(stock.products.single['name'], '苹果');
  });
  screenTest('S1-10 模拟条码匹配添加新批次', (t) async {
    await start(t);
    await tap(t, find.byTooltip('添加记录'));
    await tap(t, find.text('手动添加'));
    await tap(t, find.byTooltip('扫码'));
    expect(find.text('新增批次'), findsOneWidget);
    await tap(t, find.text('直接指定到期日'));
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(stock.products, hasLength(4));
    expect(stock.batches(1), hasLength(3));
  });
  screenTest('S1-10 首页扫码，保存并继续扫同码只新增批次', (t) async {
    await start(t, seed: false);
    await tap(t, find.byTooltip('扫码入库'));
    expect(find.text('001'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, '苹果');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('保存并继续扫码'));
    await t.pumpAndSettle();
    await tap(t, find.text('保存并继续扫码'));
    expect(stock.products, hasLength(1));
    expect(stock.lots, hasLength(1));
    expect(find.text('新增批次'), findsOneWidget);
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(stock.products, hasLength(1));
    expect(stock.batches(1), hasLength(2));
    expect(stock.lots.map((v) => v['qty']), [scale, scale]);
  });
  screenTest('S1-10 重扫同码保留日期模式，切换未知码不改原商品', (t) async {
    await start(t);
    await tap(t, find.byTooltip('扫码入库'));
    await tap(t, find.text('直接指定到期日'));
    await tap(t, find.byTooltip('扫码'));
    expect(find.text('原到期日'), findsOneWidget);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (m) async => ' 0099 ');
    await tap(t, find.byTooltip('从图片识别条码'));
    expect(find.text('添加记录'), findsOneWidget);
    expect(find.text('0099'), findsOneWidget);
    expect(find.text('原到期日'), findsOneWidget);
    expect(stock.product(1)['barcode'], '001');
    expect(stock.batches(1), hasLength(2));
    await t.enterText(find.byType(TextFormField).first, '不同单位');
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(stock.products, hasLength(4));
  });
  screenTest('S1-10 图片无条码或空白，保留手填信息', (t) async {
    await start(t, seed: false);
    await tap(t, find.byTooltip('添加记录'));
    await tap(t, find.text('手动添加'));
    await t.enterText(find.byType(TextFormField).first, '手录');
    await t.ensureVisible(find.text('更多模块'));
    await t.pumpAndSettle();
    await tap(t, find.text('更多模块'));
    await tap(t, find.text('条码'));
    await tap(t, find.text('应用到本次'));
    await t.enterText(find.widgetWithText(TextFormField, '条码 / 店内码'), 'A123');
    int calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (m) async {
      expect(m.method, 'readCode');
      if (++calls == 1) {
        throw PlatformException(code: 'device', message: '未识别到条码');
      }
      return ' ';
    });
    await tap(t, find.byTooltip('从图片识别条码'));
    expect(find.text('未识别到条码'), findsOneWidget);
    await tap(t, find.byTooltip('从图片识别条码'));
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(stock.products.single['barcode'], 'A123');
    expect(stock.products.single['name'], '手录');
  });
  screenTest('S1-30 拒绝通知权限不启用、不排程、不发送', (t) async {
    await start(t, seed: false);
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (m) async {
      calls.add(m.method);
      if (m.method == 'permission') return false;
      return {'hour': 9, 'minute': 0, 'enabled': false, 'allowed': false};
    });
    await tap(t, find.text('我的'));
    await t.scrollUntilVisible(find.text('每日库存提醒'), 180,
        scrollable: find.byType(Scrollable).first);
    await tap(t, find.text('每日库存提醒'));
    expect(find.text('未获通知权限，请打开系统通知设置'), findsOneWidget);
    await t.ensureVisible(find.text('发送测试通知'));
    await t.pumpAndSettle();
    await tap(t, find.text('发送测试通知'));
    expect(calls.where((m) => m == 'permission'), hasLength(2));
    expect(calls, isNot(contains('schedule')));
    expect(calls, isNot(contains('test')));
  });
  screenTest('S1-15 S1-31 设置与规则编辑器', (t) async {
    await start(t, width: 320);
    await tap(t, find.text('我的'));
    await t.scrollUntilVisible(find.text('每日库存提醒'), 180,
        scrollable: find.byType(Scrollable).first);
    await tap(t, find.text('每日库存提醒'));
    expect(enabled, isTrue);
    await t.scrollUntilVisible(find.text('临期规则'), -180,
        scrollable: find.byType(Scrollable).first);
    await tap(t, find.text('临期规则'));
    await capture(t, 'rules');
    await tap(t, find.text('化妆品动态规则'));
    await capture(t, 'formula');
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(find.text('临期规则'), findsOneWidget);
  });
  screenTest('S1-10 拒绝摄像头权限或取消，仍可手动录入', (t) async {
    await start(t, seed: false);
    await tap(t, find.byTooltip('添加记录'));
    await tap(t, find.text('手动添加'));
    await t.enterText(find.byType(TextFormField).first, '手动录入');
    bool denied = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async {
      if (denied) throw PlatformException(code: 'device', message: '相机权限未开启');
      return null;
    });
    await tap(t, find.byTooltip('扫码'));
    expect(find.text('相机权限未开启'), findsOneWidget);
    denied = false;
    await tap(t, find.byTooltip('扫码'));
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(stock.products.single['name'], '手动录入');
    expect(stock.products.single['barcode'], '');
  });
  screenTest('S1-09 相册取消不创建图片，封面顺序保存到商品', (t) async {
    await start(t, seed: false);
    await tap(t, find.byTooltip('添加记录'));
    await tap(t, find.text('手动添加'));
    await t.enterText(find.byType(TextFormField).first, '测试图片');
    await tap(t, find.text('添加图片'));
    await tap(t, find.text('从相册选择'));
    expect(find.text('封面'), findsNothing);
    int index = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            device, (call) async => 'test-cover-${++index}.jpg');
    for (final method in ['拍照', '从相册选择']) {
      await tap(t, find.text('添加图片'));
      await tap(t, find.text(method));
    }
    await tap(t, find.byType(Image).last);
    await tap(t, find.text('设为封面'));
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(photos(stock.products.single),
        ['test-cover-2.jpg', 'test-cover-1.jpg']);
  });
  screenTest('S1-09 图片前后移动、移除和扫码关联保留待保存图片', (t) async {
    await start(t);
    await tap(t, find.byTooltip('添加记录'));
    await tap(t, find.text('手动添加'));
    int index = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device,
            (m) async => m.method == 'scan' ? '001' : 'new-${++index}.jpg');
    for (int i = 0; i < 3; i++) {
      await tap(t, find.text('添加图片'));
      await tap(t, find.text('拍照'));
    }
    await tap(t, find.byType(Image).last);
    await tap(t, find.text('向前移动'));
    await tap(t, find.byType(Image).first);
    await tap(t, find.text('向后移动'));
    await tap(t, find.byType(Image).last);
    await tap(t, find.text('移除图片'));
    await tap(t, find.byTooltip('扫码'));
    await tap(t, find.text('直接指定到期日'));
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(photos(stock.product(1)), ['new-3.jpg', 'new-1.jpg']);
  });
}
