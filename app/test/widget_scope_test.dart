import 'dart:convert';
import 'package:expiry/main.dart';
import 'package:expiry/inventory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Inventory s;
  setUp(() async {
    stock = s = await demo.fixture();
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(widgetChannel, null);
    await s.db.close();
  });

  Future<int> create(String kind, String name, [int parent = 0]) async {
    await s.saveNode(kind, name, parent: parent);
    return s.nodes.singleWhere((n) => n['name'] == name)['id'];
  }

  Map<String, dynamic> link(int node, int id) =>
      {'space': s.space, 'node': node, 'lot': id, 'state': '在用'};

  test('S3-14 S4-08 子目录、祖先位置和多标签一致，范围外不共享名称', () async {
    final folder = await create('文件夹', '厨房');
    final cold = await create('文件夹', '冷藏', folder);
    final fridge = await create('位置', '冰箱');
    final shelf = await create('位置', '上层', fridge);
    final tag = await create('标签', '常用');
    final child = await create('标签', '早餐', tag);
    final other = await create('标签', '新购');
    await s.save(demo.milk, {
      ...demo.stock(1, 2),
      'folder': cold,
      'location': shelf,
      'tags': jsonEncode([child, other])
    });
    final id = s.lots.single['id'];
    await s.save({'name': '外部商品'}, {'qty': 1});
    for (final node in [folder, cold, fridge, shelf, tag, child, other]) {
      final snapshot = widgetSnapshot(s, node: node);
      expect(snapshot['valid'], true);
      expect(snapshot['scopeTitle'], s.path(node));
      expect(jsonEncode(snapshot), isNot(contains('外部商品')));
      final rows = snapshot['rows'] as List;
      expect(rows, hasLength(2));
      expect(rows.singleWhere((r) => r['included'])['id'], id);
      expect(widgetRoute(s, link(node, id))!.lot!['id'], id);
      expect(widgetRoute(s, link(node, 0))!.lot, isNull);
      expect(widgetRoute(s, link(node, s.lots.last['id'])), isNull);
    }
    expect(widgetRoute(s, {...link(0, 0), 'state': '临期'})!.state, '临期');
  });

  test('S3-14 S4-08 归档、回收、删目录、切空间与无效链接均拒绝', () async {
    final node = await create('位置', '冷冻室');
    final old = link(0, 0);
    final pid = await s.save(demo.milk, demo.stock(1, 2));
    final lot = s.lots.single;
    await s.change(pid, '归档', {lot['id']: lot['qty']});
    expect(widgetRoute(s, link(0, lot['id'])), isNull);
    await s.softDelete([s.lots.single]);
    expect(widgetRoute(s, link(0, lot['id'])), isNull);
    await s.removeNode(node);
    expect(widgetSnapshot(s, node: node)['valid'], false);
    expect(widgetRoute(s, link(node, 0)), isNull);
    for (final bad in [
      {...old, 'lot': -1},
      {...old, 'node': '1'},
      {...old, 'space': null},
      {...old, 'state': '删除'}
    ]) {
      expect(widgetRoute(s, bad), isNull);
    }
    await s.saveSpace('店铺');
    await s.preference('activeSpace', s.spaces.last['id']);
    expect(widgetRoute(s, old), isNull);
    expect(widgetRoute(s, link(0, 0)), isNotNull);
  });

  test('S4-08 自动刷新与保存串行，错误不覆盖原范围，失败后可重试', () async {
    final tag = await create('标签', '备用');
    final seen = <int>[];
    var previous = 0;
    messenger.setMockMethodCallHandler(widgetChannel, (call) async {
      if (call.method == 'scope') return previous;
      final id = call.arguments['node'] as int;
      if (call.method == 'setScope') {
        if (id == 0) throw PlatformException(code: 'denied');
        previous = id;
      }
      seen.add(id);
      return null;
    });
    await Future.wait([
      publishIosWidgets(s),
      publishIosWidgets(s, node: tag),
      publishIosWidgets(s)
    ]);
    expect(seen, [0, tag, tag]);
    await expectLater(
        publishIosWidgets(s, node: 0), throwsA(isA<PlatformException>()));
    await expectLater(publishIosWidgets(s, node: -1), throwsFormatException);
    await publishIosWidgets(s);
    expect(seen, [0, tag, tag, tag]);
  });

  testWidgets('S4-08 组件设置保留英文界面下的原始路径，选择后回显', (t) async {
    late int id;
    await t.runAsync(() async {
      id = await create('位置', '今日库存显示范围');
      await s.saveSetting('语言', 'English');
    });
    int choice = 0;
    messenger.setMockMethodCallHandler(widgetChannel, (call) async {
      if (call.method == 'scope') return choice;
      if (call.method == 'setScope') choice = call.arguments['node'];
      return null;
    });
    await t.pumpWidget(const MaterialApp(home: WidgetRangePage()));
    await t.pumpAndSettle();
    expect(find.text('Today widget scope'), findsOneWidget);
    final raw = find.text('今日库存显示范围');
    await t.ensureVisible(raw);
    await t.tap(raw);
    await t.pumpAndSettle();
    expect(choice, id);
    expect(t.takeException(), isNull);
  });
}
