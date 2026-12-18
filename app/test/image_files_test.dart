import 'dart:io';
import 'package:expiry/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('S1-09 清理商品副本可重试，保留原图及无关文件', () async {
    final root = await Directory.systemTemp.createTemp('expiry-images-');
    final images = await Directory('${root.path}/images').create();
    final copy = File('${images.path}/product-123.jpg');
    final other = File('${images.path}/original.jpg');
    final original = File('${root.path}/product-123.jpg');
    final files = [copy, other, original];
    try {
      for (final file in files) {
        await file.writeAsBytes([1, 2, 3]);
      }
      await removeFile(copy.path);
      expect(await copy.exists(), isFalse);
      for (final file in files) {
        await removeFile(file.path);
      }
      expect(await original.readAsBytes(), [1, 2, 3]);
      expect(await other.readAsBytes(), [1, 2, 3]);
    } finally {
      for (final file in files) {
        if (await file.exists()) await file.delete();
      }
      await images.delete();
      await root.delete();
    }
  });
}
