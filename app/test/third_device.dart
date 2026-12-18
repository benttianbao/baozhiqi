// 仅供独立 .qa 包使用。本文件不在正式程序的依赖树中。
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:sqflite/sqflite.dart';
import 'package:expiry/main.dart' as app;
import 'package:expiry/inventory.dart';
import 'package:expiry/database.dart';
import 'package:expiry/domain.dart';
import 'third_cases.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final root = await getDatabasesPath();
  if (!root.contains('/com.local.expiry.qa/')) {
    throw StateError('Requires QA package');
  }
  final log = ValueNotifier<String>('检查中');
  runApp(MaterialApp(
      home: Scaffold(
          body: SafeArea(
              child: Center(
                  child: ValueListenableBuilder<String>(
                      valueListenable: log,
                      builder: (c, value, _) => Text(value)))))));
  for (final id in thirdIds) {
    final db = '$root/s3-case-$id.db';
    try {
      await databaseFactory.deleteDatabase(db);
      await thirdCase(id, databaseFactory, db);
      await databaseFactory.deleteDatabase(db);
      log.value = 'S3-$id PASS';
      debugPrintSynchronously('S3QA PASS $id');
    } catch (e, st) {
      log.value = 'S3-$id FAIL $e';
      debugPrintSynchronously('S3QA FAIL $id $e $st');
      return;
    }
  }
  final lunar = await app.device
      .invokeListMethod<String>('lunarMonth', {'year': 2024, 'month': 2});
  if (lunar == null ||
      lunar.length != 29 ||
      lunar[9] != '正月' ||
      lunar[10] != '初二') {
    debugPrintSynchronously('S3QA FAIL lunar');
    log.value = '农历校验失败';
    return;
  }
  debugPrintSynchronously('S3QA PASS lunar');
  final db = '$root/expiry.db';
  app.stock = Inventory(await openStore(databaseFactory, db));
  await app.stock.load();
  if (app.stock.products.isEmpty) {
    final pid = await app.stock.save({
      ...milk,
      'capacity': '250 ml',
      'rating': 4,
      'listPrice': '36',
      'spec': '每箱 12 盒',
      'description': '早餐饮品',
      'barcode': '6942209666097'
    }, {
      'qty': 1750 * scale,
      'paid': '28',
      'bought': shift(today(), -3),
      'uses': 3,
      'made': shift(today(), -3),
      'original': shift(today(), 4),
      'period': 24,
      'periodUnit': '小时'
    });
    await app.stock.change(pid, '开封', {1: 500 * scale});
    await app.stock.change(pid, '消耗', {2: 150 * scale, 3: 100 * scale});
    await app.stock.save({'name': '酸奶', 'units': '{"杯":1}'},
        {'qty': scale, 'original': shift(today(), -2)});
    await app.stock.save(app.stock.product(2), {
      'qty': 3 * scale,
      'currency': 'USD',
      'paid': '9',
      'original': shift(today(), 3),
      'precise': 1,
      'originalTime': '10:00'
    });
    await app.stock.save({'name': '燕麦片'}, {'qty': scale});
    final former = await app.stock.save({
      'name': '豆浆'
    }, {
      'qty': 2 * scale,
      'bought': shift(today(), -1, '月'),
      'original': today()
    });
    await app.stock.change(
        former, '归档', {app.stock.batches(former).single['id']: 2 * scale});
    final removed = await app.stock.save({'name': '面包'}, {'qty': scale});
    await app.stock.softDelete(app.stock.batches(removed));
    await app.stock.saveSpace('办公室');
    await app.stock.saveNode('位置', '冰箱');
  }
  runApp(const app.ExpiryApp());
  debugPrintSynchronously('S3QA READY');
}
