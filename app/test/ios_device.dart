// 仅在 Mac 验证脚本创建的独立模拟器中启动。正式入口不引用此文件。
import 'dart:io';
import 'package:expiry/main.dart' as app;
import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';
import 'phase_cases.dart' as second;
import 'third_cases.dart' as third;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isIOS ||
      Platform.environment['EXPIRY_SIM_CHECK'] != '1' ||
      !Platform.environment.containsKey('SIMULATOR_UDID')) {
    throw StateError('Requires an isolated iOS simulator');
  }
  runApp(const Directionality(
      textDirection: TextDirection.ltr, child: Center(child: Text('离线数据检查'))));
  final cfg = (await app.device.invokeMapMethod<String, dynamic>('settings'))!;
  final root = Directory(cfg['store'] as String);
  final report = File('${root.path}/sim-check.log');
  await report.create(exclusive: true);
  Future<void> log(String line) =>
      report.writeAsString('$line\n', mode: FileMode.append, flush: true);
  String current = 'bridge';
  try {
    final paths = await app.device.invokeListMethod<String>('backupPaths');
    final status =
        await app.device.invokeMapMethod<String, dynamic>('periodicStatus');
    final lunar = await app.device
        .invokeListMethod<String>('lunarMonth', {'year': 2024, 'month': 2});
    if (paths == null ||
        paths.first != cfg['images'] ||
        status?['days'] != 0 ||
        lunar?.length != 29 ||
        lunar?[9] != '正月' ||
        lunar?[10] != '初二' ||
        cfg['enabled'] != false ||
        await app.readWidgetRange(1) != 0) {
      throw StateError('Device channel mismatch');
    }
    await log('PASS bridge ${cfg['version']}');
    final temp = await Directory.systemTemp.createTemp('expiry-simulator');
    Future<void> run(String id, Future<void> Function(String) work) async {
      current = id;
      final path = '${temp.path}/$id.db';
      try {
        await work(path);
        await log('PASS $id');
      } finally {
        await databaseFactory.deleteDatabase(path);
      }
    }

    for (final id in second.phaseIds) {
      await run(
          'S2-$id', (path) => second.phaseCase(id, databaseFactory, path));
    }
    for (final id in third.thirdIds) {
      await run('S3-$id', (path) => third.thirdCase(id, databaseFactory, path));
    }
    await log('COMPLETE');
  } catch (error) {
    await log('FAIL $current ${error.runtimeType}');
    rethrow;
  }
}
