import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'third_cases.dart';

void main() {
  for (final id in thirdIds) {
    test('S3 $id', () async {
      final dir = await Directory.systemTemp.createTemp('expiry-s3');
      final path = '${dir.path}/case.db';
      final f = factory();
      try {
        await thirdCase(id, f, path);
      } finally {
        await f.deleteDatabase(path);
        await dir.delete();
      }
    });
  }
}
