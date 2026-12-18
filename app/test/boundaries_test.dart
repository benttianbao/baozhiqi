import 'package:expiry/domain.dart';
import 'package:expiry/database.dart';
import 'package:expiry/inventory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';

void main() {
  for (final c in [
    ('2023-01-31', 1, '月', '2023-02-28'),
    ('2026-02-28', 1, '天', '2026-03-01'),
    ('2024-02-29', 4, '年', '2028-02-29'),
    ('2024-03-01', -1, '天', '2024-02-29'),
    ('2026-12-31', 2, '月', '2027-02-28')
  ]) {
    test('S1-13 ${c.$1} 加 ${c.$2}${c.$3}',
        () => expect(shift(c.$1, c.$2, c.$3), c.$4));
  }
  for (final s in [
    '0',
    '0.000001',
    '0.010001',
    '1',
    '1.2',
    '12.3456',
    '6000.9',
    '9000000000'
  ]) {
    test('S1-12 数量往返 $s', () => expect(decimal(quantity(s)), s));
  }
  for (final take in [1, 100, 249, 250, 251, 499, 500, 1499, 1500]) {
    test('S1-20 扣减 $take ml 后原批与拆出批次守恒', () async {
      final db = await fixture();
      addTearDown(db.db.close);
      await db.save(milk, stock(6, 15));
      await db.change(1, '消耗', {1: take * scale});
      expect(sumLots(db.lots), (1500 - take) * scale);
      final opened = db.lots.where((l) => l['opened'] != '');
      expect(sumLots(opened), (1500 - take) % 250 * scale);
      for (final l in opened) {
        expect(l['expiry'], shift(today(), 2));
      }
      await db.undo(1, 2);
      expect(db.lots.single['qty'], 1500 * scale);
    });
  }
  test('S1-16 S1-31 重启后读取设置与新批次', () async {
    final db = await fixture();
    addTearDown(db.db.close);
    await db.preference('grouped', 0);
    await db.preference('defaultRule', 5);
    await db.save(milk, stock(2, 9));
    final restored = Inventory(db.db);
    await restored.load();
    expect(restored.prefs['grouped'], 0);
    expect(restored.lots.first['critical'], shift(today(), 6));
  });
  test('S1-18 S1-22 拆分、丢弃、撤销与旧流水', () async {
    final db = await fixture();
    addTearDown(db.db.close);
    await db.save(milk, stock(6, 15));
    await db.change(1, '拆分', {1: 250 * scale});
    expect(db.lots.length, 2);
    await db.change(1, '丢弃', {2: 250 * scale});
    final history = await db.history(1);
    expect(history[1]['prior'], isNull);
    expect(history[1]['delta'], 0);
    expect(history.first['delta'], -250 * scale);
    await db.undo(1, history.first['id']);
    expect(sumLots(db.lots), 1500 * scale);
  });
  test('S1-15 千批次同一事务重算', () async {
    final db = await fixture();
    addTearDown(db.db.close);
    await db.save(milk, stock(1, 15));
    final batch = db.db.batch();
    for (int i = 1; i < 1000; i++) {
      batch.insert('lot', {...db.lots.first}..remove('id'));
    }
    await batch.commit(noResult: true);
    await db.saveRule(const Rule(1, '提前', 4));
    expect(db.lots.where((l) => l['critical'] == shift(today(), 11)),
        hasLength(1000));
  });
  test('S1-07 S1-32 拒绝篡改基础单位', () async {
    final db = await fixture();
    addTearDown(db.db.close);
    await db.save(milk, stock(1, 15));
    await expectLater(
        db.save({...db.products.first, 'units': '{"克":1}', 'pack': ''},
            db.lots.first),
        throwsFormatException);
    expect(units(db.products.single)['ml'], 1);
  });
  test('S1-21 无原到期日开启，按开封期计算', () {
    expect(
        effective({
          ...lotDefaults(),
          'opened': '2026-01-31',
          'periodUnit': '月',
          'period': 1
        }),
        '2026-02-28');
  });
}
