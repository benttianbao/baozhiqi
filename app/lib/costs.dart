import 'domain.dart';

const currencies = [
  'CNY',
  'HKD',
  'TWD',
  'MOP',
  'USD',
  'EUR',
  'GBP',
  'JPY',
  'KRW',
  'SGD',
  'AUD',
  'CAD',
  'CHF',
  'NZD',
  'THB'
];
const productInfo = {
  'rating': 0,
  'description': '',
  'capacity': '',
  'listPrice': '',
  'listCurrency': 'CNY'
};
const lotInfo = {'currency': 'CNY', 'paid': '', 'purchaseQty': 0, 'uses': 0};

void validateCurrencies(List<String> codes) {
  require(
      codes.isNotEmpty &&
          codes.every(currencies.contains) &&
          codes.toSet().length == codes.length,
      '请至少选择一个常用币种，不能重复');
}

void checkProductInfo(RowData p) {
  require(p['rating'] is int && p['rating'] >= 0 && p['rating'] <= 5,
      '评分须为 1 到 5 星或未评分');
  require(currencies.contains(p['listCurrency']), '请选择标价币种');
  if (p['listPrice'] != '') quantity(p['listPrice']);
}

void checkLotInfo(RowData l) {
  require(currencies.contains(l['currency']), '请选择购入币种');
  require(l['uses'] is int && l['uses'] >= 0 && l['uses'] <= 999999999,
      '使用次数须为 0 到 999999999 的整数');
  require(
      l['purchaseQty'] is int &&
          l['purchaseQty'] >= 0 &&
          l['purchaseQty'] <= limit,
      '购入数量超出范围');
  if (l['paid'] != '') {
    require(l['price'] == '', '购入总额和手填单价请选填一项');
    require(l['purchaseQty'] > 0, '请填写购入数量');
    quantity(l['paid']);
  } else if (l['price'] != '') {
    quantity(l['price']);
  }
}

// 金额和数量均以百万分之一为最小输入单位。使用整数比值计算，显示时才四舍五入。
final _scale = BigInt.from(scale);
String moneyRatio(BigInt numerator, BigInt denominator, {int digits = 2}) {
  require(
      numerator >= BigInt.zero &&
          denominator > BigInt.zero &&
          digits >= 0 &&
          digits <= 6,
      '金额或除数无效');
  final factor = BigInt.from(10).pow(digits);
  final n = (numerator * factor + denominator ~/ BigInt.two) ~/ denominator;
  if (n == BigInt.zero && numerator > BigInt.zero) {
    return '<${digits == 0 ? "1" : "0.${'1'.padLeft(digits, '0')}"}';
  }
  final whole = n ~/ factor;
  if (digits == 0) return whole.toString();
  final tail = (n % factor).toString().padLeft(digits, '0');
  return '$whole.$tail';
}

class LotCost {
  final RowData lot;
  LotCost(this.lot);
  String get currency => lot['currency'];
  int get _paid => lot['paid'] == '' ? 0 : quantity(lot['paid']);
  int get _basis => lot['purchaseQty'];
  int get _price => lot['price'] == '' ? 0 : quantity(lot['price']);
  bool get priced => lot['paid'] != '' ? _paid > 0 && _basis > 0 : _price > 0;
  String? get unitPrice {
    if (!priced) return null;
    if (lot['paid'] == '') return decimal(_price);
    return moneyRatio(BigInt.from(_paid), BigInt.from(_basis), digits: 6);
  }

  // 购入总额及当时的数量随拆分保留作为计价依据，库存价值只按当前余量累加。
  (int, int) get rate => lot['paid'] == '' ? (_price, scale) : (_paid, _basis);
  String? _average(int count) => _paid > 0 && count > 0
      ? moneyRatio(BigInt.from(_paid), _scale * BigInt.from(count))
      : null;
  String? get perUse => _average(lot['uses']);
  String? perDay(String now) {
    if (lot['bought'] == '' || _paid == 0) return null;
    return _average(days(validDay(lot['bought']), validDay(now)) + 1);
  }
}

Map<String, String> inventoryValues(Iterable<RowData> lots) {
  // 先合并相同比率的余量，再按币种汇总，避免拆成多份后逐份舍入导致差额。
  final grouped = <(String, int, int), BigInt>{};
  for (final l in lots) {
    final c = LotCost(l);
    if (!c.priced || l['qty'] <= 0 || (l['deletedAt'] ?? 0) != 0) continue;
    final (paid, basis) = c.rate;
    final key = (c.currency, paid, basis);
    grouped[key] = (grouped[key] ?? BigInt.zero) + BigInt.from(l['qty']);
  }
  final totals = <String, BigInt>{};
  for (final e in grouped.entries) {
    final (currency, paid, basis) = e.key;
    final value =
        (e.value * BigInt.from(paid) * _scale + BigInt.from(basis ~/ 2)) ~/
            BigInt.from(basis);
    totals[currency] = (totals[currency] ?? BigInt.zero) + value;
  }
  return totals.map((k, v) => MapEntry(k, moneyRatio(v, _scale * _scale)));
}
