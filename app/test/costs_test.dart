import 'package:expiry/domain.dart';
import 'package:expiry/costs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final row = <String, dynamic>{
    ...lotInfo,
    'price': '',
    'paid': '12.5',
    'purchaseQty': 500 * scale,
    'qty': 500 * scale,
    'bought': '2026-12-16',
    'uses': 4
  };
  test('S3-28 商品评分与两种价格独立校验', () {
    checkProductInfo({
      ...productInfo,
      'rating': 5,
      'listPrice': '23.5',
      'listCurrency': 'HKD'
    });
    for (final p in [
      {'rating': 6},
      {'rating': -1},
      {'listPrice': '-1'},
      {'listCurrency': '???'}
    ]) {
      expect(() => checkProductInfo({...productInfo, ...p}),
          throwsFormatException);
    }
  });
  test('S3-29 单价和成本按购入量，日均含购买当天', () {
    checkLotInfo(row);
    final c = LotCost({...row, 'qty': 100 * scale});
    expect(c.unitPrice, '0.025000');
    expect(c.perUse, '3.13');
    expect(c.perDay('2026-12-16'), '12.50');
    expect(c.perDay('2026-12-17'), '6.25');
    expect(c.perDay('2026-12-15'), isNull);
  });
  test('S3-29 未知数量、日期、次数、无价格、无效除数', () {
    expect(LotCost({...row, 'purchaseQty': 0}).unitPrice, isNull);
    expect(LotCost({...row, 'bought': ''}).perDay('2026-12-17'), isNull);
    expect(LotCost({...row, 'uses': 0}).perUse, isNull);
    expect(LotCost({...row, 'paid': ''}).perUse, isNull);
    expect(LotCost({...row, 'paid': '0'}).priced, isFalse);
    for (final v in [
      {'purchaseQty': 0},
      {'uses': -1},
      {'paid': '1.2345678'},
      {'currency': 'XXX'},
      {'price': '3'}
    ]) {
      expect(() => checkLotInfo({...row, ...v}), throwsFormatException);
    }
  });
  test('S3-29 分份库存价值、旧单价、回收和币种隔离', () {
    expect(
        inventoryValues([
          {...row, 'qty': 210 * scale},
          {...row, 'qty': 290 * scale},
          {...row, 'paid': '', 'price': '2', 'currency': 'USD'},
          {...row, 'qty': 0},
          {...row, 'deletedAt': 1}
        ]),
        {'CNY': '12.50', 'USD': '1000.00'});
    expect(
        inventoryValues([
          {...row, 'price': '9000000000', 'paid': '', 'qty': limit}
        ]),
        {'CNY': '81000000000000000000.00'});
    expect(
        LotCost({...row, 'paid': '0.000001', 'purchaseQty': limit}).unitPrice,
        '<0.000001');
  });
}
