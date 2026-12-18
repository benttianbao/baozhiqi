import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:expiry/main.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/inventory.dart';

import 'fixture.dart' as demo;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String? code;
  setUp(() async {
    stock = await demo.fixture();
    code = '001';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            device, (m) async => m.method == 'scan' ? code : null);
    await stock.save(demo.milk, demo.stock(2, 1));
    await stock.save(stock.product(1), demo.stock(2, 2));
    await stock.save(stock.product(1), demo.stock(3, 30));
    await stock.save({'name': '酸奶'}, {'qty': scale});
  });
  tearDown(() async {
    await stock.db.close();
    stock.dispose();
  });
  Future<void> pump(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(360, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(w is ExpiryApp ? w : MaterialApp(home: w));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  testWidgets('S2-08/22 长按菜单、全选半选、折叠与清除', (t) async {
    await pump(t, const ExpiryApp());
    await t.longPress(find.text('鲜牛奶'));
    await t.pumpAndSettle();
    expect(find.byType(Checkbox), findsNothing);
    await tap(t, find.text('多选'));
    expect(find.text('1 种 / 3 批'), findsOneWidget);
    await tap(t, find.byTooltip('展开批次'));
    await tap(t, find.byType(Checkbox).at(1));
    expect(t.widget<Checkbox>(find.byType(Checkbox).first).value, isNull);
    for (int i = 0; i < 2; i++) {
      await tap(t, find.byTooltip('展开批次'));
    }
    expect(find.text('1 种 / 2 批'), findsOneWidget);
    await t.ensureVisible(find.text('酸奶'));
    await t.pumpAndSettle();
    await tap(t, find.text('酸奶'));
    expect(find.text('2 种 / 3 批'), findsOneWidget);
    await t.ensureVisible(find.byType(Checkbox).first);
    await t.pumpAndSettle();
    await tap(t, find.byType(Checkbox));
    expect(find.text('2 种 / 4 批'), findsOneWidget);
    await tap(t, find.byType(Checkbox));
    expect(find.text('1 种 / 1 批'), findsOneWidget);
    await tap(t, find.byTooltip('退出多选'));
    await tap(t, find.text('临期'));
    await t.runAsync(() => stock.preference('multiLong', 1));
    await t.pumpAndSettle();
    await t.longPress(find.text('鲜牛奶'));
    await t.pumpAndSettle();
    expect(find.text('1 种 / 2 批'), findsOneWidget);
    await tap(t, find.byTooltip('退出多选'));
    expect(find.text('酸奶'), findsNothing);
  });
  testWidgets('S2-22 复制预填并取消', (t) async {
    final draft = copyProfile(stock.product(1));
    expect(draft.containsKey('id'), false);
    await pump(t, EditPage(seed: draft));
    expect(find.text('鲜牛奶'), findsOneWidget);
    expect(stock.products.length, 2);
    expect(stock.lots.length, 4);
  });
  testWidgets('S2-18 未知码、取消和已有档案选择', (t) async {
    await pump(t, const ScanPage());
    code = null;
    await tap(t, find.text('扫码入库'));
    expect(find.text('尚未扫码'), findsOneWidget);
    code = '998';
    await tap(t, find.text('扫码入库'));
    await tap(t, find.text('取消'));
    code = '001';
    await tap(t, find.text('扫码入库'));
    expect(find.text('新增批次'), findsOneWidget);
    await tap(t, find.text('补货到已有批次'));
    expect(find.text('选择批次'), findsOneWidget);
    expect(stock.lots.length, 4);
  });
  for (final mode in ['出库', '调整']) {
    testWidgets('S2-19/20 $mode 同码多批核对后取消', (t) async {
      await pump(t, const ScanPage());
      await tap(t, find.text(mode));
      await tap(t, find.text('扫码$mode'));
      await tap(t, find.textContaining('#1 ·'));
      if (mode == '出库') {
        expect(find.textContaining('整批归档'), findsOneWidget);
        await tap(t, find.text('按数量出库'));
      }
      expect(find.textContaining('当前库存'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(stock.lots.first['qty'], 500 * scale);
    });
  }
  testWidgets('S2-18 同码补货后停在结果页，主动继续后才可新增批次', (t) async {
    await pump(t, const ScanPage());
    await tap(t, find.text('扫码入库'));
    await tap(t, find.text('补货到已有批次'));
    await tap(t, find.textContaining('#1 ·'));
    await tap(t, find.text('确认补货'));
    await t.pump(const Duration(seconds: 4));
    expect(find.text('本次已提交 1 笔'), findsOneWidget);
    expect(stock.lots.first['qty'], 750 * scale);
    expect(stock.lots.length, 4);
    await tap(t, find.text('继续扫码入库'));
    await tap(t, find.text('新增批次'));
    await tap(t, find.text('直接指定到期日'));
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(find.text('本次已提交 2 笔'), findsOneWidget);
    expect(stock.batches(1).length, 4);
    expect(stock.products.length, 2);
    expect((await stock.history(1)).length, 5);
  });
  testWidgets('S2-19 超量失败、定向部分出库和整批归档', (t) async {
    await pump(t, const ScanPage());
    await tap(t, find.text('出库'));
    await tap(t, find.text('扫码出库'));
    await tap(t, find.textContaining('#2 ·'));
    await tap(t, find.text('按数量出库'));
    await t.enterText(find.byType(TextFormField).first, '9');
    await tap(t, find.text('确认出库'));
    expect(find.text('库存不足'), findsOneWidget);
    expect((await stock.history(1)).length, 3);
    await t.enterText(find.byType(TextFormField).first, '1');
    await tap(t, find.text('确认出库'));
    expect(stock.lots[1]['qty'], 250 * scale);
    await tap(t, find.text('继续扫码出库'));
    await tap(t, find.textContaining('#2 ·'));
    await tap(t, find.textContaining('整批归档'));
    await tap(t, find.text('确定'));
    expect(stock.lots[1]['qty'], 0);
    expect(stock.lots[0]['qty'], 500 * scale);
    expect((await stock.history(1)).first['action'], '归档');
  });
  testWidgets('S2-20 未知码、无效数字、改余量和撤销', (t) async {
    await pump(t, const ScanPage());
    await tap(t, find.text('调整'));
    code = '999';
    await tap(t, find.text('扫码调整'));
    expect(find.textContaining('未找到此条码'), findsOneWidget);
    code = '001';
    await tap(t, find.text('扫码调整'));
    await tap(t, find.textContaining('#1 ·'));
    final input = find.byType(TextFormField).first;
    expect(t.widget<TextFormField>(input).initialValue, '500');
    await t.enterText(input, '-1');
    await t.pumpAndSettle();
    expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '确认调整'))
            .onPressed,
        isNull);
    expect((await stock.history(1)).length, 3);
    await t.enterText(input, '400');
    await t.pumpAndSettle();
    await tap(t, find.text('确认调整'));
    final move = (await stock.history(1)).first;
    expect(move['delta'], -100 * scale);
    await stock.undo(1, move['id']);
    expect(stock.lots.first['qty'], 500 * scale);
  });
  testWidgets('S2-10 扫码盘点只接受首次录入，手动修正不立即写库存', (t) async {
    await stock.beginCount('复核');
    await pump(t, const AuditPage(1));
    await tap(t, find.text('扫码'));
    await tap(t, find.textContaining('#1 ·').hitTestable());
    await tap(t, find.text('确定'));
    await tap(t, find.text('扫码'));
    await tap(t, find.textContaining('#1 ·').hitTestable());
    expect(find.textContaining('已录入，请在列表中手动修改'), findsOneWidget);
    await tap(t, find.textContaining('鲜牛奶 · #1'));
    await t.enterText(find.byType(TextFormField), '401');
    await tap(t, find.text('确定'));
    expect((await stock.lines(1)).first['actual'], 401 * scale);
    expect(stock.lots.first['qty'], 500 * scale);
    expect((await stock.history(1)).length, 3);
  });
  testWidgets('S2-24 扫码搜索不会入库', (t) async {
    await pump(t, const ExpiryApp());
    await tap(t, find.byTooltip('搜索'));
    await tap(t, find.byTooltip('扫码搜索'));
    expect(find.text('酸奶'), findsNothing);
    expect(stock.lots.length, 4);
  });
  testWidgets('S2-03/04/05 在筛选目录新增时继承文件夹位置标签', (t) async {
    await t.runAsync(() async {
      await stock.saveNode('位置', '冰箱');
      await stock.saveNode('标签', '常用');
      await stock.saveNode('文件夹', '冷藏', location: 2, tags: [3]);
    });
    await pump(
        t,
        const EditPage(scope: {
          'folder': [4]
        }));
    await t.enterText(find.byType(TextFormField).first, '橙子');
    await tap(t, find.widgetWithText(TextButton, '保存'));
    expect(stock.lots.last['folder'], 4);
    expect(stock.lots.last['location'], 2);
    expect(stock.lots.last['tags'], '[3]');
  });
  for (final w in [
    const Filters({}),
    const Manage('文件夹'),
    const Manage('空间'),
    const Overview(),
    const ShortcutsPage(),
    const NodeEditor('文件夹', null)
  ]) {
    testWidgets('S2 小屏界面 ${w.runtimeType} $w ${w is Manage ? w.kind : ""}',
        (t) async {
      await pump(t, w);
      expect(t.takeException(), isNull);
    });
  }
}
