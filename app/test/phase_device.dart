// 仅供独立 .qa 包使用。本文件不在正式程序的依赖树中。
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:sqflite/sqflite.dart';
import 'package:expiry/main.dart' as app;
import 'package:expiry/inventory.dart';
import 'package:expiry/database.dart';
import 'package:expiry/domain.dart';
import 'phase_cases.dart';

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
  for (final id in phaseIds) {
    final db = '$root/s2-case-$id.db';
    try {
      await databaseFactory.deleteDatabase(db);
      await phaseCase(id, databaseFactory, db);
      await databaseFactory.deleteDatabase(db);
      log.value = 'S2-$id PASS';
      debugPrintSynchronously('S2QA PASS $id');
    } catch (e, st) {
      log.value = 'S2-$id FAIL $e';
      debugPrintSynchronously('S2QA FAIL $id $e $st');
      return;
    }
  }
  final db = '$root/s2-demo.db';
  app.stock = Inventory(await openStore(databaseFactory, db));
  await app.stock.load();
  if (app.stock.products.isEmpty) {
    final pid = await app.stock.save(
        {'name': '鲜奶', 'barcode': '6942209666097', 'units': '{"盒":1}'},
        {'qty': 2 * scale, 'original': today()});
    await app.stock.save(app.stock.product(pid),
        {'qty': 2 * scale, 'original': shift(today(), 1)});
    await app.stock.save(app.stock.product(pid),
        {'qty': 3 * scale, 'original': shift(today(), 30)});
    await app.stock.save({'name': '酸奶', 'units': '{"盒":1}'},
        {'qty': scale, 'original': shift(today(), 21)});
    await app.stock.saveSpace('办公室');
    await app.stock.saveNode('位置', '冰箱');
  }
  runApp(const app.ExpiryApp());
  debugPrintSynchronously('S2QA READY');
}
