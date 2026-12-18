import 'dart:ffi';
import 'dart:io';
import 'package:expiry/database.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/inventory.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

DatabaseFactory factory() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));
  }
  return databaseFactoryFfiNoIsolate;
}

Future<Inventory> fixture() async {
  final store = Inventory(await openStore(factory(), inMemoryDatabasePath));
  await store.load();
  return store;
}

final milk = {
  ...productDefaults(),
  'name': '鲜牛奶',
  'units': '{"ml":1,"盒":250,"箱":3000}',
  'pack': '盒',
  'barcode': '001'
};
RowData stock(int boxes, int life) => {
      ...lotDefaults(),
      'qty': quantity('$boxes', 250),
      'made': today(),
      'original': shift(today(), life),
      'period': 2,
      'life': life
    };
