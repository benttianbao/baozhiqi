import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'fixture.dart';
import 'phase_cases.dart';

void main() {
  for (final id in phaseIds) {
    test('S2-${id.toString().padLeft(2, "0")} 业务规则、边界与流水核对',
        () => phaseCase(id, factory(), inMemoryDatabasePath));
  }
}
