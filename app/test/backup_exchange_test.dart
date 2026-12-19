import 'dart:convert';
import 'dart:io';
import 'package:expiry/backup.dart';
import 'package:expiry/inventory.dart';
import 'package:expiry/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;

void main() {
  late Inventory s;
  late Directory root, images;
  late File backup;
  setUp(() async {
    s = await demo.fixture();
    root = await Directory.systemTemp.createTemp('expiry-exchange');
    images = await Directory('${root.path}/images').create();
    backup = File('${root.path}/inventory.bzq');
  });
  tearDown(() async {
    await s.db.close();
    for (final folder in [images, root]) {
      await for (final f in folder.list(followLinks: false)) {
        if (f is File) await f.delete();
      }
      await folder.delete();
    }
  });
  test('S3-06 S4-07 空库和带图备份回验，不生成恢复副本', () async {
    await exportBackup(s, images, backup);
    await BackupPlan.verify(s, backup);
    expect(await images.list().length, 0);
    final f = await File('${images.path}/product-123.jpg')
        .writeAsBytes([255, 216, 1, 255, 217]);
    await s.save({
      ...demo.milk,
      'photos': jsonEncode([f.path])
    }, demo.stock(1, 3));
    await exportBackup(s, images, backup);
    await BackupPlan.verify(s, backup);
    expect(await images.list().length, 1);
    final bytes = await backup.readAsBytes();
    for (final invalid in [
      bytes.sublist(0, bytes.length - 1),
      [...bytes, 0],
      bytes..last = 0
    ]) {
      await backup.writeAsBytes(invalid);
      await expectLater(BackupPlan.verify(s, backup), throwsFormatException);
      expect(await images.list().length, 1);
      expect(s.lots, hasLength(1));
    }
  });
  test('S3-06 S4-07 图片无效时不发布文件，原图与流水不变', () async {
    final f = await File('${images.path}/product-bad.jpg')
        .writeAsBytes([11, 12, 13, 14]);
    final pid = await s.save({
      ...demo.milk,
      'photos': jsonEncode([f.path])
    }, demo.stock(1, 3));
    await expectLater(
        writeVerifiedBackup(s, images, root), throwsFormatException);
    expect(await root.list().length, 1);
    expect(await f.readAsBytes(), [11, 12, 13, 14]);
    expect(await s.history(pid), hasLength(1));
  });

  // 仅在开发机显式指定 QA 样本目录时执行。所有写操作均在独立临时目录。
  const source = String.fromEnvironment('QA_BACKUPS');
  if (source.isNotEmpty) {
    test('S3-08 S4-07 Android 实机定期备份恢复，再导出并对账', () async {
      final files = await Directory(source)
          .list(followLinks: false)
          .where((f) => f is File && f.path.endsWith('.bzq'))
          .cast<File>()
          .toList();
      expect(files, isNotEmpty);
      for (final sample in files) {
        await BackupPlan.verify(s, sample);
        final plan = await BackupPlan.inspect(s, images, sample);
        await plan.restore(s, images);
        final exported = await writeVerifiedBackup(s, images, root);
        final copy = await BackupPlan.inspect(s, images, exported);
        try {
          expect(copy.tables.keys, unorderedEquals(plan.tables.keys));
          for (final table in plan.tables.keys) {
            final before = plan.tables[table]!, after = copy.tables[table]!;
            if (table == 'product') {
              expect(before.length, after.length);
              for (final p in before) {
                final restored =
                    after.singleWhere((row) => row['id'] == p['id']);
                expect({...restored, 'photos': p['photos']}, p);
                final a = photos(p), b = photos(restored);
                expect(a.length, b.length);
                for (int i = 0; i < a.length; i++) {
                  expect(await File(b[i]).readAsBytes(),
                      await File(a[i]).readAsBytes());
                }
              }
            } else if (table == 'daily_stat') {
              expect(after, containsAll(before));
            } else {
              expect(after, unorderedEquals(before), reason: table);
            }
          }
          final db = copy.tables;
          // ignore: avoid_print
          print(
              'PASS exchange tables=${db.length} rows=${db['lot']!.length} movements=${db['movement']!.length} photos=${db['product']!.expand(photos).length}');
        } finally {
          await copy.discard();
        }
      }
    });
  }
}
