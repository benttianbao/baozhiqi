import 'package:expiry/main.dart';
import 'package:expiry/domain.dart' show scale;
import 'package:expiry/inventory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String? csv;
  final calls = <String>[];
  setUp(() async {
    stock = await demo.fixture();
    csv = null;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async {
      calls.add(call.method);
      if (call.method == 'readCsv') {
        return csv;
      }
      if (call.method == 'clearCache') {
        return 2;
      }
      if (call.method == 'scan') {
        return '001';
      }
      return null;
    });
  });
  tearDown(() async {
    await stock.db.close();
  });
  Future<void> start(WidgetTester t, {Widget? page}) async {
    t.view.physicalSize = const Size(320, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t
        .pumpWidget(page == null ? const ExpiryApp() : MaterialApp(home: page));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.pumpAndSettle();
    final f = find.text(text).last;
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('S3-15/27 调序、特大字号与长按直达，返回未新增', (t) async {
    await t.runAsync(() async {
      await stock.saveSetting('字号', '特大');
      await stock.saveSetting('底部导航', navItems.reversed.toList());
      await stock.saveSetting('快捷菜单', ['手动添加', '历史商品']);
    });
    await start(t);
    expect(t.getCenter(find.text('我的')).dx,
        lessThan(t.getCenter(find.text('首页').last).dx));
    await t.tap(find.byTooltip('添加记录'));
    await t.pumpAndSettle();
    expect(find.text('历史商品'), findsOneWidget);
    expect(find.text('批量出库'), findsNothing);
    await t.tapAt(const Offset(30, 50));
    await t.pumpAndSettle();
    await t.longPress(find.byTooltip('添加记录'));
    await t.pumpAndSettle();
    expect(find.byType(EditPage), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(stock.lots, isEmpty);
  });
  testWidgets('S3-11/22 跨分类暂时隐藏已填字段，恢复原值', (t) async {
    await t.runAsync(() async {
      await stock.saveTemplate('药品', [...coreFields, '批号']);
    });
    await start(t, page: const EditPage());
    expect(find.byKey(const ValueKey('批号')), findsNothing);
    await tap(t, '分类');
    await tap(t, '药品');
    final code = find.descendant(
        of: find.byKey(const ValueKey('批号')),
        matching: find.byType(TextFormField));
    await t.enterText(code, 'A-001');
    await t.pumpAndSettle();
    await tap(t, '药品');
    await tap(t, '食品');
    expect(code, findsNothing);
    await tap(t, '食品');
    await tap(t, '药品');
    expect(find.text('A-001'), findsOneWidget);
    await tap(t, '更多模块');
    await tap(t, '条码');
    await tap(t, '应用到本次');
    expect(find.byKey(const ValueKey('条码')), findsOneWidget);
    expect(stock.entryFields('药品'), isNot(contains('条码')));
    expect(stock.lots, isEmpty);
  });
  testWidgets('S3-23 日期输入、部分日期、日历切换和取消', (t) async {
    await start(t);
    await t.longPress(find.byTooltip('添加记录'));
    await t.pumpAndSettle();
    await tap(t, '生产日期');
    final input = find.descendant(
        of: find.byType(BottomSheet), matching: find.byType(TextField));
    await t.enterText(input, '20260229');
    await tap(t, '确定');
    expect(find.textContaining('请补全有效日期'), findsOneWidget);
    await tap(t, '上月');
    await tap(t, '确定');
    expect(find.textContaining('请补全有效日期'), findsOneWidget);
    await t.enterText(input, '20280229');
    await t.pumpAndSettle();
    expect(find.text('2028-02-29'), findsOneWidget);
    await t.tap(find.byTooltip('切换到日历'));
    await t.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tap(t, '取消');
    await tap(t, '确定');
    expect(find.text('2028-02-29'), findsOneWidget);
    await tap(t, '生产日期');
    await tap(t, '昨天');
    await tap(t, '取消');
    expect(find.text('2028-02-29'), findsOneWidget);
    expect(stock.lots, isEmpty);
  });
  testWidgets('S3-25 关联扫码格式仅影响待保存草稿', (t) async {
    await t.runAsync(() async {
      await stock.save(
          {...demo.milk, 'brand': '牧场', 'spec': '250ml'}, demo.stock(1, 2));
      await stock.saveSetting('扫码名称', '品牌、名称和规格');
    });
    await start(t,
        page: EditPage(product: stock.product(1), formatOnOpen: true));
    expect(find.text('牧场 鲜牛奶 250ml'), findsOneWidget);
    expect(stock.product(1)['name'], '鲜牛奶');
  });
  testWidgets('S3-04/05 文件选择取消、映射、错误预览、取消导入和空导出', (t) async {
    await start(t, page: CsvPage(() => []));
    await tap(t, '选择 CSV 文件');
    expect(find.text('选择 CSV 文件'), findsOneWidget);
    csv = '品名,数量\n茶,1\n牛奶,-1';
    await tap(t, '选择 CSV 文件');
    await tap(t, '预览记录');
    expect(find.textContaining('查看 1 条失败原因'), findsOneWidget);
    await tap(t, '开始导入');
    await tap(t, '取消');
    expect(stock.lots, isEmpty);
    await tap(t, '导出');
    await tap(t, '导出 11 列');
    expect(find.text('没有可导出的数据'), findsOneWidget);
    expect(calls, isNot(contains('writeCsv')));
  });
  testWidgets('S3-08 默认关闭、目录取消、授权失效、失败和关闭', (t) async {
    int days = 0;
    bool cancel = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async {
      if (call.method == 'periodicStatus') {
        return {
          'days': days,
          'last': 0,
          'valid': false,
          'scheduled': days > 0,
          'error': '',
          'folder': '本地'
        };
      }
      if (call.method == 'periodicConfigure') {
        if (cancel) {
          return null;
        }
        days = call.arguments['days'];
        return true;
      }
      if (call.method == 'periodicNow') {
        return false;
      }
      return null;
    });
    await start(t, page: const PeriodicPage());
    expect(find.text('定期备份已关闭'), findsOneWidget);
    await tap(t, '每天 · 选择目录');
    expect(days, 0);
    cancel = false;
    await tap(t, '每周 · 选择目录');
    expect(days, 7);
    expect(find.textContaining('授权或系统任务已失效'), findsOneWidget);
    await tap(t, '立即备份到此目录');
    expect(find.text('尚未成功备份'), findsOneWidget);
    await tap(t, '关闭并释放目录授权');
    expect(days, 0);
  });
  testWidgets('S3-31 深浅模式及跟随系统，六种主题色重读', (t) async {
    await t.runAsync(() async {
      await stock.saveSetting('显示模式', '深色');
      await stock.saveSetting('主题色', '玫红');
      await stock.load();
    });
    await start(t);
    ThemeData active() => Theme.of(t.element(find.byType(Home)));
    expect(active().brightness, Brightness.dark);
    expect(active().appBarTheme.backgroundColor, const Color(0xffa52b68));
    expect(optionLists['主题色'], hasLength(6));
    await t.runAsync(() async {
      await stock.saveSetting('显示模式', '浅色');
    });
    await t.pumpAndSettle();
    expect(active().brightness, Brightness.light);
    await t.runAsync(() async {
      await stock.saveSetting('显示模式', '跟随系统');
    });
    t.binding.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.binding.platformDispatcher.clearPlatformBrightnessTestValue);
    await t.pumpAndSettle();
    expect(active().brightness, Brightness.dark);
  });
  testWidgets('S3-23 保存并继续沿用关联范围，禁用后不带入', (t) async {
    await t.runAsync(() async {
      await stock.saveNode('文件夹', '食品');
      await stock.saveNode('位置', '冷藏');
      await stock.saveNode('标签', '早餐');
      await stock.saveSetting('默认生产日', '昨天');
      await stock.saveSetting('默认期限单位', '周');
      await stock.saveSetting('常用单位', ['听', '罐']);
    });
    final folder = stock.tree('文件夹').last['id'],
        location = stock.tree('位置').single['id'],
        tag = stock.tree('标签').single['id'];
    final scope = {
      'folder': [folder],
      'location': [location],
      'tags': [tag]
    };
    await start(t, page: EditPage(scope: scope));
    expect(find.text('冷藏'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, '豆浆');
    await tap(t, '保存并继续');
    final l = stock.lots.single;
    expect(l['folder'], folder);
    expect(l['location'], location);
    expect(tagsOf(l), [tag]);
    expect(l['lifeUnit'], '周');
    expect(l['made'], inputShortcut('昨天', stock.now));
    expect(stock.products.first['units'], '{"听":1}');
    expect(find.text('豆浆'), findsNothing);
    expect(find.text('冷藏'), findsOneWidget);
    await t.runAsync(() async {
      for (final k in ['关联文件夹', '关联位置', '关联标签']) {
        await stock.saveSetting(k, false);
      }
    });
    await t.pumpWidget(MaterialApp(
        home: EditPage(key: const ValueKey('fresh'), scope: scope)));
    await t.pumpAndSettle();
    expect(find.text('冷藏'), findsNothing);
    expect(find.text('位置'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, '茶');
    await tap(t, '保存并继续');
    final last = stock.lots.last;
    expect(last['folder'], stock.defaultFolder);
    expect(last['location'], 0);
    expect(tagsOf(last), isEmpty);
  });
  testWidgets('S3-04 点击确认只写入合法行，返回结果页不重复写入', (t) async {
    csv = '名称,数量\n茶,1\n牛奶,-1';
    await start(t, page: CsvPage(() => []));
    await tap(t, '选择 CSV 文件');
    await tap(t, '开始导入');
    await tap(t, '确认导入');
    expect(find.text('成功 1 条 / 跳过 0 条 / 失败 1 条'), findsOneWidget);
    expect(stock.lots, hasLength(1));
    await tap(t, '完成');
    expect(stock.lots, hasLength(1));
  });
  testWidgets('S3-05 导入后直接导出当前筛选，排除归档和失败行', (t) async {
    csv = '名称,数量\n茶,1\n茶叶,-1\n茶包,0\n牛奶,2';
    await start(t);
    await t.tap(find.byTooltip('搜索'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '茶');
    await tap(t, '我的');
    await tap(t, 'CSV 导入导出');
    await tap(t, '选择 CSV 文件');
    await tap(t, '开始导入');
    await tap(t, '确认导入');
    expect(find.text('成功 3 条 / 跳过 0 条 / 失败 1 条'), findsOneWidget);
    await tap(t, '导出');
    await tap(t, '导出范围');
    await tap(t, '当前筛选');
    expect(find.text('当前筛选 · 1 条'), findsOneWidget);
  });
  testWidgets('S3-27 文件夹和多选按原批次去重，分份仍逐条操作', (t) async {
    await t.runAsync(() async {
      final pid = await stock.save(demo.milk, demo.stock(4, 7));
      await stock.change(pid, '开封', {1: 500 * scale});
      await stock.preference('multiLong', 1);
    });
    expect(stock.lots, hasLength(3));
    await start(t);
    t.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('默认文件夹'), 360,
        scrollable: find
            .descendant(
                of: find.byType(Drawer), matching: find.byType(Scrollable))
            .first);
    await tap(t, '默认文件夹');
    expect(find.text('2 批 · 默认文件夹'), findsOneWidget);
    await t.longPress(find.text('鲜牛奶').first);
    await t.pumpAndSettle();
    expect(find.text('1 种 / 2 批'), findsOneWidget);
    expect(find.text('批量操作 · 2 批（3 条）'), findsOneWidget);
    await tap(t, '批量操作 · 2 批（3 条）');
    await tap(t, '出库');
    expect(find.textContaining('每条出库数量'), findsOneWidget);
    await tap(t, '取消');
    expect(stock.lots, hasLength(3));
  });
  testWidgets('S3-27 高级筛选、总览与全批开封计数相同，空筛选返回零批', (t) async {
    await t.runAsync(() async {
      final pid = await stock.save(demo.milk, demo.stock(2, 7));
      await stock.change(pid, '开封', {1: 500 * scale});
    });
    expect(stock.lots, hasLength(2));
    await start(t, page: const Overview());
    expect(find.textContaining('1 种 · 1 批 ·'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: Filters({})));
    await t.pumpAndSettle();
    expect(find.text('查看 1 批'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(
        home: Filters({'word': '不匹配'}, key: ValueKey('empty'))));
    await t.pumpAndSettle();
    expect(find.text('查看 0 批'), findsOneWidget);
  });
  testWidgets('S3-32 清理缓存不改库存，且仅发出清理请求', (t) async {
    await t.runAsync(() async => stock.save(demo.milk, demo.stock(1, 2)));
    final before = stock.lots.single;
    await start(t, page: const MaintenancePage());
    await tap(t, '清理缓存');
    expect(calls, ['clearCache']);
    expect(stock.lots.single, equals(before));
  });
}
