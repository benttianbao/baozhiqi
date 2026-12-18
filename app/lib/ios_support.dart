part of 'main.dart';

// iOS 容器的 UUID 在重新安装升级时可能变化。只重定位本应用已存在的图片。
Future<void> relocateImages(Database db, Directory images) async {
  final names = await images
      .list(followLinks: false)
      .where((f) => f is File)
      .map((f) => f.uri.pathSegments.last)
      .toSet();
  await db.transaction((tx) async {
    for (final p in await tx.query('product', columns: ['id', 'photos'])) {
      final original = photos(p);
      final updated = original.map((path) {
        final old = File(path);
        final name = old.uri.pathSegments.last;
        if (!names.contains(name) ||
            old.parent.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull !=
                'images' ||
            !RegExp(r'^product-[a-zA-Z0-9_-]+\.jpg$').hasMatch(name)) {
          return path;
        }
        return File.fromUri(images.uri.resolve(name)).path;
      }).toList();
      if (jsonEncode(updated) != jsonEncode(original)) {
        await tx.update('product', {'photos': jsonEncode(updated)},
            where: 'id=?', whereArgs: [p['id']]);
      }
    }
  });
}

RowData widgetSnapshot(Inventory s) {
  final names = {for (final p in s.products) p['id']: p['name']};
  final rows = s.lots.toList()..sort(byDate);
  return {
    'space': s.space,
    'language': s.option('语言'),
    'rows': [
      for (final l in rows)
        {
          'id': l['id'],
          'batch': batchId(l),
          'name': names[l['pid']],
          'archived': l['qty'] == 0,
          'expiry': l['expiry'] ?? '',
          'time': l['expiryTime'] ?? '',
          'critical': l['critical'] ?? ''
        }
    ]
  };
}

bool backupDue(int days, int last, int now) {
  if (days != 1 && days != 7) return false;
  return last == 0 || now - last >= Duration(days: days).inMilliseconds;
}

Future<File> writeVerifiedBackup(
    Inventory s, Directory images, Directory target) async {
  final name = 'inventory-${DateTime.now().microsecondsSinceEpoch}';
  final temp = File('${target.path}/.$name.partial');
  try {
    await exportBackup(s, images, temp);
    final plan = await BackupPlan.inspect(s, images, temp);
    await plan.discard();
    return await temp.rename('${target.path}/$name.bzq');
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

bool _backingUp = false;
Future<bool> checkIosBackup({bool force = false}) async {
  if (_backingUp) return false;
  _backingUp = true;
  try {
    final state =
        (await device.invokeMapMethod<String, dynamic>('periodicStatus'))!;
    if (![1, 7].contains(state['days'])) return false;
    if (!force &&
        !backupDue(state['days'], state['last'],
            DateTime.now().millisecondsSinceEpoch)) return true;
    final paths = (await device.invokeListMethod<String>('backupPaths'))!;
    await writeVerifiedBackup(
        stock, Directory(paths.first), Directory(state['path']));
    await device.invokeMethod('periodicResult', {'ok': true});
    return true;
  } catch (_) {
    try {
      await device.invokeMethod('periodicResult', {'ok': false});
    } on PlatformException {/* 下次进入应用重试 */}
    return false;
  } finally {
    _backingUp = false;
  }
}
