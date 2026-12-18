import 'dart:io';
import 'package:expiry/database.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/inventory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'fixture.dart';

void main() {
  late Inventory db;
  setUp(() async {
    db = await fixture();
  });
  tearDown(() async => db.db.close());
  for (final fail in [false, true]) {
    test('S1-06 v1 迁移 19 条，注入异常 $fail', () async {
      final dir = Directory.systemTemp.createTempSync('expiry-test');
      final path = '${dir.path}/expiry.db';
      final f = factory();
      final old = await f.openDatabase(path,
          options: OpenDatabaseOptions(
              version: 1,
              onCreate: (d, _) async {
                await d.execute(
                    'CREATE TABLE item(id INTEGER PRIMARY KEY,name TEXT,category TEXT,barcode TEXT,production_date INTEGER,shelf_life_value INTEGER,shelf_life_unit INTEGER,expiry_date INTEGER,quantity REAL,unit TEXT,note TEXT,status INTEGER,created_at INTEGER,updated_at INTEGER)');
                for (int i = 0; i < 19; i++) {
                  await d.rawInsert(
                      "INSERT INTO item VALUES(?, '鲜牛奶','食品','001',0,30,0,0,?,'盒','保留',?,1,2)",
                      [i + 1, i == 18 && fail ? -1 : 2.5, i == 1 ? 2 : 0]);
                }
              }));
      await old.close();
      if (fail) {
        await expectLater(openStore(f, path), throwsA(anything));
        final d = await f.openDatabase(path);
        expect(await d.getVersion(), 1);
        expect(await d.query('item'), hasLength(19));
        expect(
            await d.rawQuery("SELECT name FROM sqlite_master WHERE name='lot'"),
            isEmpty);
        await d.close();
      } else {
        final d = await openStore(f, path);
        expect(await d.query('product'), hasLength(1));
        final rows = await d.query('lot');
        expect(rows, hasLength(19));
        expect(rows.first['qty'], 2500000);
        expect(rows[1]['qty'], 0);
        expect(rows.last['note'], '保留');
        await d.close();
      }
      await f.deleteDatabase(path);
      if (dir.listSync().isEmpty) dir.deleteSync();
    });
  }
  test('S1-05 外键和数量约束', () async {
    await db.save(milk, stock(1, 10));
    expect(await db.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    expect(
        (await db.db.rawQuery("PRAGMA index_list('lot')"))
            .map((r) => r['name']),
        unorderedEquals(['dates', 'perProduct', 'retention', 'bySupplier']));
    await expectLater(db.db.rawUpdate('UPDATE lot SET qty=-1'),
        throwsA(isA<DatabaseException>()));
  });
  test('S1-07 S1-11 S1-16 S1-18 S1-22 S1-33 新增到归档', () async {
    final id = await db.save(milk, stock(6, 10));
    await db.save({...db.product(id), 'name': '纯牛奶'}, db.lots.first);
    expect(db.product(id)['name'], '纯牛奶');
    await db.change(id, '开封', {1: 250 * scale});
    expect(db.lots, hasLength(2));
    expect(sumLots(db.lots), 1500 * scale);
    expect(db.lots.last['expiry'], shift(today(), 2));
    await db.change(id, '消耗', recommend(db.lots, 100 * scale, today()));
    expect(db.lots.last['qty'], 150 * scale);
    await db.undo(id, (await db.history(id)).first['id']);
    expect(db.lots.last['qty'], 250 * scale);
    await db.change(id, '调整', {2: 200 * scale});
    await db.change(id, '补货', {1: 250 * scale});
    await db.change(id, '丢弃', {1: 1500 * scale, 2: 200 * scale});
    expect(db.lots.every((l) => stateOf(l, db.now) == '已归档'), true);
    expect(
        (await db.history(id)).fold<int>(0, (n, r) => n + (r['delta'] as int)),
        0);
    await db.delete(id);
    expect(db.products, isEmpty);
    expect(db.lots, isEmpty);
  });
  test('S1-17 S1-23 优先已开封再先到期，跳过过期', () async {
    final pid = await db.save(milk, stock(1, 1));
    final p = db.product(pid);
    await db.save(p, {...stock(1, 3), 'opened': today()});
    await db
        .save(p, {...stock(1, 1), 'made': '', 'original': shift(today(), -1)});
    final take = recommend(db.lots, 300 * scale, today());
    expect(take, {2: 250 * scale, 1: 50 * scale});
    await db.change(pid, '消耗', take);
    expect(sumLots(db.lots), 450 * scale);
    expect(
        () => recommend(db.lots, 201 * scale, today()), throwsFormatException);
    await expectLater(db.change(pid, '消耗', {3: 1}), throwsFormatException);
  });
  test('S1-19 S1-21 整批开启不延长', () async {
    await db.save(milk, stock(1, 1));
    await db.change(1, '开封', {1: 250 * scale});
    expect(db.lots.single['expiry'], shift(today(), 1));
  });
  test('S1-20 自动拆分后撤销', () async {
    await db.save(milk, stock(6, 15));
    await db.change(1, '消耗', {1: 100 * scale});
    expect(db.lots.last['qty'], 150 * scale);
    expect(db.lots.last['parent'], 1);
    expect(db.lots.first['qty'], 1250 * scale);
    await db.undo(1, 2);
    expect(db.lots.single['qty'], 1500 * scale);
    await expectLater(db.undo(1, 2), throwsFormatException);
  });
  test('S1-32 事务中途失败回滚', () async {
    await db.save(milk, stock(1, 10));
    await db.save(db.product(1), stock(2, 10));
    await expectLater(
        db.change(1, '消耗', {1: 1, 2: 501 * scale}), throwsFormatException);
    await db.load();
    expect(db.lots, hasLength(2));
    expect(sumLots(db.lots), 750 * scale);
    expect(await db.history(1), hasLength(2));
  });
  test('S1-15 S1-31 规则批量重算、重名、删除、设置', () async {
    await db.save(milk, stock(2, 100));
    await db.save(db.product(1), {...stock(1, 100), 'rule': 3});
    await db.saveRule(const Rule(0, '测试', 5));
    await expectLater(
        db.saveRule(const Rule(0, '测试', 7)), throwsFormatException);
    await db.preference('defaultRule', 6);
    expect(db.lots.first['critical'], shift(today(), 95));
    expect(db.lots.last['critical'], shift(today(), 85));
    await db.preference('defaultRule', 1);
    await db.saveRule(const Rule(1, '提前', 12));
    expect(db.lots.first['critical'], shift(today(), 88));
    await db.deleteRule(db.rules[6]!);
    expect(db.rules.containsKey(6), false);
  });
}
