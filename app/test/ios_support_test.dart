import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:expiry/main.dart';
import 'package:expiry/backup.dart';
import 'package:expiry/inventory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart' as demo;

void main() {
  late Inventory s;
  late Directory root, images;
  setUp(() async {
    s = await demo.fixture();
    root = await Directory.systemTemp.createTemp('expiry-ios');
    images = await Directory('${root.path}/images').create();
  });
  tearDown(() async {
    await s.db.close();
    for (final folder in [images, root]) {
      await for (final f in folder.list()) {
        if (f is File) await f.delete();
      }
      await folder.delete();
    }
  });
  for (final size in [
    const Size(375, 667),
    const Size(393, 852),
    const Size(852, 393)
  ]) {
    testWidgets('S4-03 iOS 首页安全区 $size', (t) async {
      stock = s;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        t.view.padding = size.width > size.height
            ? const FakeViewPadding(left: 59, right: 59, bottom: 21)
            : const FakeViewPadding(top: 59, bottom: 34);
        await t.pumpWidget(const ExpiryApp());
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final rect = t.getRect(find.byType(Navigator).first);
        expect(rect.left, t.view.padding.left);
        expect(rect.right, size.width - t.view.padding.right);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    });
  }
  test('S4-02 切换容器只重定位已存在的本应用照片', () async {
    final photo = await File('${images.path}/product-a.jpg')
        .writeAsBytes([255, 216, 255, 217]);
    final paths = [
      '/old/images/product-a.jpg',
      '/old/images/product-gone.jpg',
      '/outside/product-a.jpg'
    ];
    await s.save({...demo.milk, 'photos': jsonEncode(paths)}, demo.stock(1, 3));
    await relocateImages(s.db, images);
    await relocateImages(s.db, images);
    await s.load();
    expect(photos(s.products.single),
        [photo.uri.toFilePath(), paths[1], paths[2]]);
    expect((await s.history(1)).length, 1);
  });
  testWidgets('S4-07 首次备份、未到期跳过、手动强制及目录失效反馈', (t) async {
    stock = s;
    final messages = <bool>[];
    var last = 0;
    var path = root.path;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      switch (call.method) {
        case 'periodicStatus':
          return {'days': 1, 'last': last, 'path': path};
        case 'backupPaths':
          return [images.path];
        case 'periodicResult':
          messages.add(call.arguments['ok']);
          if (messages.last) last = DateTime.now().millisecondsSinceEpoch;
          return null;
        default:
          fail('Unexpected method ${call.method}');
      }
    });
    try {
      await t.runAsync(() async {
        expect(await checkIosBackup(), isTrue);
        expect(await checkIosBackup(), isTrue);
        expect(messages, [true]);
        expect(await checkIosBackup(force: true), isTrue);
        path = '${root.path}/missing';
        expect(await checkIosBackup(force: true), isFalse);
        expect(messages, [true, true, false]);
        expect(
            await root.list().where((f) => f.path.endsWith('.bzq')).length, 2);
      });
    } finally {
      messenger.setMockMethodCallHandler(device, null);
    }
  });
  test('S4-07 日、周边界和禁用', () {
    const d = 86400000;
    expect(backupDue(1, 0, 20), isTrue);
    expect(backupDue(1, 20, d + 19), isFalse);
    expect(backupDue(1, 20, d + 20), isTrue);
    expect(backupDue(7, 20, 7 * d + 19), isFalse);
    expect(backupDue(7, 20, 7 * d + 20), isTrue);
    expect(backupDue(0, 0, d), isFalse);
    expect(backupDue(-1, 0, d), isFalse);
  });
  test('S4-07 输出可回读，照片丢失时不覆盖原文件、不留半成品', () async {
    final photo = await File('${images.path}/product-a.jpg')
        .writeAsBytes([255, 216, 1, 255, 217]);
    await s.save({
      ...demo.milk,
      'photos': jsonEncode([photo.path])
    }, demo.stock(1, 3));
    final file = await writeVerifiedBackup(s, images, root);
    final plan = await BackupPlan.inspect(s, images, file);
    expect(plan.tables['movement']!.length, 1);
    await plan.discard();
    final before = await file.readAsBytes();
    await photo.delete();
    await expectLater(
        writeVerifiedBackup(s, images, root), throwsFormatException);
    expect(await file.readAsBytes(), before);
    expect(await root.list().length, 2);
  });
  test('S4-08 仅含当前空间可见数据，归档不丢，排除回收站和隐私字段', () async {
    expect(widgetSnapshot(s)['rows'], isEmpty);
    final id =
        await s.save({...demo.milk, 'description': '不应出现'}, demo.stock(2, 3));
    await s.save(s.product(id), demo.stock(1, 2));
    final l = s.lots.last;
    await s.change(id, '归档', {l['id']: l['qty']});
    final payload = widgetSnapshot(s);
    expect(jsonEncode(payload), isNot(contains('不应出现')));
    expect((payload['rows'] as List).where((r) => r['archived']).length, 1);
    await s.softDelete([s.lots.first]);
    expect(widgetSnapshot(s)['rows'], hasLength(1));
    await s.saveSpace('其他空间');
    await s.preference('activeSpace', s.spaces.last['id']);
    expect(widgetSnapshot(s)['rows'], isEmpty);
  });
}
