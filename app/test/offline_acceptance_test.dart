import 'dart:convert';

import 'package:expiry/calendar_data.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/inventory.dart';
import 'package:expiry/stock_csv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  late Inventory s;
  setUp(() async {
    s = await fixture();
  });
  tearDown(() async {
    await s.db.close();
    s.dispose();
  });

  test('S3-17 M4 deleting a folder returns all eight lots to default',
      () async {
    await s.saveNode('文件夹', '冷藏');
    final id = s.tree('文件夹').singleWhere((r) => r['name'] == '冷藏')['id'];
    for (var i = 0; i < 8; i++) {
      await s.save({'name': '食品$i'}, {'qty': scale, 'folder': id});
    }
    expect(s.lots.where((r) => r['folder'] == id), hasLength(8));
    await s.removeNode(id);
    await s.load();
    expect(s.lots.where((r) => r['folder'] == s.defaultFolder), hasLength(8));
    expect(sumLots(s.lots), 8 * scale);
    await expectLater(s.removeNode(s.defaultFolder), throwsFormatException);
  });

  test('S3-17 M5 saved week filter includes both boundaries over 200 lots',
      () async {
    final day = today();
    final text = [
      '名称,到期日期,数量',
      for (var i = 0; i < 200; i++) '商品$i,${shift(day, i % 10 - 1)},1',
    ].join('\n');
    expect((await importCsv(s, CsvSheet(text).preview(s))).saved, 200);
    final filter = {
      'expiryFrom': day,
      'expiryTo': shift(day, 7),
      'state': ['临期'],
    };
    await s.saveList('一周内要吃的', filter);
    await s.load();
    final restored = jsonDecode(s.lists.single['criteria']);
    expect(restored, filter);
    final selected = s.filtered(restored);
    expect(selected, hasLength(160));
    for (var d = 0; d <= 7; d++) {
      expect(
          selected.where((r) => r['expiry'] == shift(day, d)), hasLength(20));
    }
    await s.bulk({selected.first['id']}, '归档', 0);
    expect(s.filtered(restored), hasLength(159));
  });

  test('S3-17 M6 March event counts match SQL and March 12', () async {
    for (final (i, due)
        in ['03-01', '03-02', '03-12', '04-20', '04-21'].indexed) {
      await s.save({
        'name': '食品$i'
      }, {
        'qty': scale,
        'original': '2032-$due',
        if (i >= 3) 'made': '2032-03-12',
      });
    }
    // Keep the added-date events out of March even when the test runs in March.
    await s.db.update(
        'lot', {'created': DateTime(2032, 2, 1).millisecondsSinceEpoch});
    await s.load();
    final events = s.eventsOf('2032-03');
    final sql = await s.db.rawQuery(
      "SELECT count(*) AS n FROM lot WHERE expiry BETWEEN '2032-03-01' AND '2032-03-31' AND qty>0",
    );
    expect(events.where((e) => e.kind == '到期'), hasLength(sql.single['n']));
    expect(sql.single['n'], 3);
    expect(events.where((e) => e.kind == '临期'), hasLength(1));
    expect(events.where((e) => e.kind == '生产'), hasLength(2));
    expect(events, hasLength(6));
    expect(events.where((e) => e.when == '2032-03-12'), hasLength(3));
  });

  test('S3-17 M10 archive three products once and roll back a mixed retry',
      () async {
    for (var i = 0; i < 4; i++) {
      await s.save({'name': '商品$i'}, {'qty': scale});
    }
    final ids = s.lots.map((l) => l['id'] as int).toList();
    final before = (await s.activity()).length;
    await s.bulk(ids.take(3).toSet(), '归档', 0);
    expect(s.filtered({}).single['id'], ids.last);
    expect(s.lots.where((l) => l['qty'] == 0), hasLength(3));
    expect((await s.activity()).length, before + 3);
    await expectLater(
        s.bulk({ids.last, ids.first}, '归档', 0), throwsFormatException);
    await s.load();
    expect(s.filtered({}).single['id'], ids.last);
    expect((await s.activity()).length, before + 3);
  });

  test('S3-17 M12 three CSV fields with BOM and eleven legacy columns',
      () async {
    await s.save({'name': '鲜奶,原味'}, {'qty': scale});
    final csv = stockCsv(s, s.lots, {'名称', '数量', '单位'});
    expect(utf8.encode(csv).take(3), [0xef, 0xbb, 0xbf]);
    final sheet = CsvSheet(csv);
    expect(sheet.header, ['名称', '数量', '单位']);
    expect(sheet.rows.last, hasLength(3));
    expect(sheet.rows.last.first, '鲜奶,原味');
    expect(CsvSheet(stockCsv(s, s.lots)).header, hasLength(11));
    expect(() => stockCsv(s, s.lots, {'数量'}), throwsFormatException);
  });
}
