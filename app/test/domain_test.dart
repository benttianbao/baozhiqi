import 'package:expiry/domain.dart';
import 'package:flutter_test/flutter_test.dart' hide matches;

void main() {
  for (final c in <(int, int, int)>[
    (1, 0, 7),
    (2, 30, 18),
    (2, 179, 32),
    (2, 180, 30),
    (2, 400, 66),
    (2, 719, 119),
    (2, 720, 125),
    (2, 1000, 125),
    (3, 10, 4),
    (3, 15, 4),
    (3, 16, 5),
    (3, 20, 5),
    (3, 29, 5),
    (3, 30, 10),
    (3, 60, 10),
    (3, 89, 10),
    (3, 90, 15),
    (3, 120, 15),
    (3, 179, 15),
    (3, 180, 20),
    (3, 300, 20),
    (3, 364, 20),
    (3, 365, 45),
    (3, 800, 45),
    (4, 200, 100),
    (4, 600, 120),
    (5, 90, 30),
    (5, 0, 7),
    (5, -1, 7)
  ]) {
    test('S1-14 模板 ${c.$1} 保质期 ${c.$2}',
        () => expect(templates[c.$1 - 1].lead(c.$2, 7), c.$3));
  }
  test('S1-13 日期', () {
    expect(shift('2024-01-31', 1, '月'), '2024-02-29');
    expect(shift('2024-02-29', 1, '年'), '2025-02-28');
    expect(shift('2025-12-31', 1), '2026-01-01');
    expect(days('2026-03-01', '2026-04-01'), 31);
  });
  test('S1-14 边界', () {
    expect(templates[0].critical('', '2026-03-15', 7), '2026-03-08');
    expect(templates[3].critical('2026-03-11', '2026-03-15', 7), '2026-03-11');
    expect(templates[2].critical('', '', 7), '');
    expect(const Rule(6, 'a', -1, [Band(1, 3, 1)]).lead(7, 9), 9);
    final l = {'qty': 1, 'expiry': '2026-03-15', 'critical': '2026-03-08'};
    for (final d in [7, 8, 15, 16]) {
      expect(
          stateOf(l, '2026-03-${d.toString().padLeft(2, '0')}'),
          d < 8
              ? '正常'
              : d > 15
                  ? '已过期'
                  : '临期');
    }
  });
  test('S1-15 非法区间', () {
    for (final list in [
      [const Band(5, 4, 1)],
      [const Band(1, 0, -1, 1, 0)],
      [const Band(1, 5, 2), const Band(4, 9, 1)]
    ]) {
      expect(() => Rule(6, 'a', -1, list).validate(), throwsFormatException);
    }
  });
  test('S1-12 换算与精度', () {
    expect(quantity('2', 3000), quantity('24', 250));
    expect(amount(quantity('6050.2'), {'箱': 3000, '盒': 250, 'ml': 1}),
        '2箱 50.2ml');
    expect(quantity('0.1') + quantity('0.2'), quantity('0.3'));
    for (final s in ['-1', '0.0000001', 'abc', '9999999999']) {
      expect(() => quantity(s, 3000), throwsFormatException);
    }
  });
  test('S1-08 匹配', () {
    final products = [
      {'name': '牛奶', 'barcode': '111', 'brand': '甲', 'spec': '200ml'}
    ];
    expect(
        matches(
            products, {'name': '牛', 'barcode': '', 'brand': '甲', 'spec': ''}),
        hasLength(1));
    expect(
        matches(products,
            {'name': '牛奶', 'barcode': '', 'brand': '甲', 'spec': '1L'}),
        isEmpty);
    expect(matches(products, {'name': '果汁', 'barcode': '111'}), hasLength(1));
  });
}
