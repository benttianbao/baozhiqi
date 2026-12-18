import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:expiry/database.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/inventory.dart';
import 'package:sqflite/sqflite.dart';
import 'fixture.dart' as demo;

void main() {
  for (final fail in [false, true]) {
    test('S2-01 数据库 v2 升级、旧快照和回滚 failure=$fail', () async {
      final dir = await Directory.systemTemp.createTemp('expiry-v2');
      final path = '${dir.path}/case.db';
      final factory = demo.factory();
      final old = await factory.openDatabase(path,
          options: OpenDatabaseOptions(
              version: 2, onCreate: (db, _) => createTables(db, 7)));
      final pid = await old.insert('product', demo.milk);
      final row = {
        ...demo.stock(2, 3),
        'pid': pid,
        'created': 1,
        'id': 1,
        'expiry': shift(today(), 3),
        'place': '原位置'
      };
      await old.insert('lot', row);
      await old.insert('movement', {
        'pid': pid,
        'at': 1,
        'action': '补货',
        'delta': scale,
        'prior': jsonEncode([
          {...row, 'qty': 250 * scale}
        ])
      });
      if (fail) await old.execute('CREATE TABLE counted(preexisting INTEGER)');
      await old.close();
      if (fail) {
        await expectLater(
            openStore(factory, path), throwsA(isA<DatabaseException>()));
        final db = await factory.openDatabase(path);
        expect(await db.getVersion(), 2);
        expect((await db.query('lot')).single.containsKey('folder'), false);
        expect((await db.query('lot')).single['qty'], 500 * scale);
        expect((await db.query('movement')).length, 1);
        await db.close();
      } else {
        final s = Inventory(await openStore(factory, path));
        await s.load();
        expect(s.lots.single['inclusive'], 0);
        expect(s.inclusive, true);
        expect(s.lots.single['expiry'], shift(today(), 3));
        await s.undo(pid, 1);
        expect(s.lots.single['qty'], 250 * scale);
        expect(s.lots.single['place'], '原位置');
        await s.preference('inclusive', 0);
        await s.db.close();
        final reopened = Inventory(await openStore(factory, path));
        await reopened.load();
        expect(reopened.inclusive, false);
        expect(reopened.lots.single['folder'], 1);
        await reopened.db.close();
      }
      await factory.deleteDatabase(path);
      await dir.delete();
    });
  }
  test('S2-02/08/11 流水写入末端失败时回滚库存与盘点状态', () async {
    final s = await demo.fixture();
    addTearDown(s.db.close);
    await s.save(demo.milk, demo.stock(2, 1));
    await s.saveSpace('办公室');
    await s.db.execute(
        "CREATE TRIGGER fail BEFORE INSERT ON movement WHEN NEW.action IN ('调入','批量出库','盘亏') BEGIN SELECT RAISE(ABORT, 'rollback'); END");
    await expectLater(
        s.transfer(1, 2, scale), throwsA(isA<DatabaseException>()));
    await expectLater(
        s.bulk({1}, '出库', scale), throwsA(isA<DatabaseException>()));
    await s.beginCount('手动');
    await s.recordCount(1, 1, 0);
    await expectLater(
        s.countStatus(1, '已完成'), throwsA(isA<DatabaseException>()));
    await s.load();
    expect(s.allLots.single['qty'], 500 * scale);
    expect((await s.activity(all: true)).length, 1);
    expect((await s.audits()).single['status'], '进行中');
  });
}
