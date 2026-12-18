import 'dart:convert';
import 'dart:math';

typedef RowData = Map<String, dynamic>;
void require(bool pass, String message) {
  if (!pass) throw FormatException(message);
}

// 日期只存本地日历日，计算天数时不受夏令时影响。
String day(DateTime d) => d.toIso8601String().substring(0, 10);
String today() => day(DateTime.now());
DateTime date(String s) => DateTime.parse('${s}T00:00:00Z');
int days(String a, String b) => date(b).difference(date(a)).inDays;
String shift(String d, int n, [String unit = '天']) {
  if (d.isEmpty) return '';
  final start = date(d);
  final m = start.month +
      (unit == '月'
          ? n
          : unit == '年'
              ? 12 * n
              : 0);
  final end = unit == '天' || unit == '周'
      ? start.add(Duration(days: unit == '周' ? 7 * n : n))
      : DateTime.utc(start.year, m,
          min(start.day, DateTime.utc(start.year, m + 1, 0).day));
  require(end.year >= 1000 && end.year <= 9999, '日期超出支持范围');
  return day(end);
}

String earlier(String a, String b) => a.isEmpty
    ? b
    : b.isEmpty || a.compareTo(b) < 0
        ? a
        : b;

String productionExpiry(String made, int count, String unit, bool inclusive) {
  if (unit == '周') return productionExpiry(made, count * 7, '天', inclusive);
  require(
      count >= 0 && count <= 365000 && ['天', '月', '年'].contains(unit), '保质期无效');
  if (made.isEmpty || count == 0) return '';
  if (unit == '天') return shift(made, inclusive ? count - 1 : count);
  final target = shift(made, count, unit);
  return inclusive && date(target).day == date(made).day
      ? shift(target, -1)
      : target;
}

String timeOf(DateTime d) => d.toIso8601String().substring(11, 16);
String validTime(String s) {
  require(
      RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$').hasMatch(s), '请填写有效时刻（时:分）');
  return s;
}

String validDay(String s) {
  final parsed = DateTime.tryParse(s);
  require(
      parsed != null &&
          parsed.year >= 1000 &&
          parsed.year <= 9999 &&
          day(parsed) == s,
      '日期无效，请补全并检查年月日');
  return s;
}

(String, String) deadline(String start, String time, int n, String unit,
    {bool inclusive = false}) {
  require(n > 0 && n <= 365000, '期限须为正整数');
  validDay(start);
  if (unit == '小时') {
    final origin = DateTime.parse('${start}T${validTime(time)}');
    require(timeOf(origin) == time && day(origin) == start, '当地时间无效');
    final end = origin.add(Duration(hours: n));
    require(end.year <= 9999, '日期超出支持范围');
    return (day(end), timeOf(end));
  }
  return (
    productionExpiry(start, n, unit, inclusive),
    time.isEmpty ? '' : validTime(time)
  );
}

// 日期精度覆盖整天。仅用于比较的 24:00 不写入数据库。
String cutoff(String d, String t) =>
    d.isEmpty ? '~' : '$d ${t.isEmpty ? "24:00" : t}';
String endKey(RowData l) => cutoff(l['expiry'], l['expiryTime'] ?? '');
(String, String) effectiveEnd(RowData l) {
  final original =
      (l['original'] as String, (l['originalTime'] ?? '') as String);
  final opened = l['opened'] as String;
  if (opened.isEmpty || l['period'] == 0) return original;
  final after = deadline(
      opened,
      l['periodUnit'] == '小时' || l['precise'] == 1 ? l['openedTime'] ?? '' : '',
      l['period'],
      l['periodUnit']);
  return cutoff(after.$1, after.$2)
              .compareTo(cutoff(original.$1, original.$2)) <
          0
      ? after
      : original;
}

String effective(RowData l) => effectiveEnd(l).$1;
String displayDate(RowData l, [String key = 'expiry']) =>
    [l[key], l['${key}Time']].where((e) => e != null && e != '').join(' ');

// M8 区间为左闭右开，0 上界表示不限。全程整数计算，比例向下取整。
class Band {
  final int low, high, fixed, num, den, plus, minimum;
  const Band(this.low, this.high, this.fixed,
      [this.num = 0, this.den = 1, this.plus = 0, this.minimum = 0]);
  factory Band.read(List v) => Band(v[0], v[1], v[2], v[3], v[4], v[5], v[6]);
  List<int> toJson() => [low, high, fixed, num, den, plus, minimum];
  int trigger(int n) =>
      fixed >= 0 ? fixed : max(n * num ~/ den + plus, minimum);
  String get label =>
      '$low 至 ${high == 0 ? '不限' : '${high - 1}'} 天 → ${fixed >= 0 ? '提前 $fixed 天' : '$num/$den + $plus 天${minimum > 0 ? '，至少 $minimum 天' : ''}'}';
}

class Rule {
  final int id;
  final String name;
  final int fixed;
  final List<Band> bands;
  const Rule(this.id, this.name, this.fixed, [this.bands = const []]);
  bool get builtin => id >= 1 && id <= 5;
  String get description =>
      fixed >= 0 ? '到期前 $fixed 天' : bands.map((v) => v.label).join('；');
  RowData get data =>
      {'name': name.trim(), 'fixed': fixed, 'bands': jsonEncode(bands)};
  factory Rule.read(RowData v) => Rule(v['id'], v['name'], v['fixed'],
      [for (final a in jsonDecode(v['bands'])) Band.read(a)]);
  void validate() {
    require(name.trim().isNotEmpty, '请输入规则名称');
    require(fixed >= -1 && fixed <= 365000, '固定天数无效');
    if (fixed >= 0) return;
    require(bands.isNotEmpty, '请添加区间');
    int last = 0;
    for (final b in [...bands]..sort((a, b) => a.low.compareTo(b.low))) {
      require(b.low >= 0 && (b.high == 0 || b.low < b.high), '请检查区间范围');
      require(b.low >= last, '区间重叠，无法保存');
      require(
          b.den > 0 &&
              b.num >= 0 &&
              b.fixed >= -1 &&
              b.minimum >= 0 &&
              b.plus >= 0 &&
              b.toJson().every((v) => v <= 365000),
          '请检查公式，分母必须大于零');
      last = b.high == 0 ? 365001 : b.high;
    }
  }

  int lead(int total, int fallback) {
    if (fixed >= 0) return fixed;
    if (total > 0) {
      for (final b in bands) {
        if (total >= b.low && (b.high == 0 || total < b.high)) {
          return b.trigger(total);
        }
      }
    }
    return fallback;
  }

  String critical(String made, String expiry, int fallback) {
    if (expiry.isEmpty) return '';
    final total = made.isEmpty ? -1 : days(made, expiry);
    return shift(
        expiry,
        -min(total < 0 ? days('1000-01-01', expiry) : total,
            lead(total, fallback)));
  }
}

const templates = [
  Rule(1, '固定天数', 7),
  Rule(2, '化妆品动态规则', -1, [
    Band(0, 180, -1, 1, 10, 15),
    Band(180, 720, -1, 1, 6),
    Band(720, 0, 125)
  ]),
  Rule(3, '食品动态规则', -1, [
    Band(0, 16, 4),
    Band(16, 30, 5),
    Band(30, 90, 10),
    Band(90, 180, 15),
    Band(180, 365, 20),
    Band(365, 0, 45)
  ]),
  Rule(4, '药品动态规则', -1, [Band(0, 0, -1, 1, 5, 0, 100)]),
  Rule(5, '通用动态规则', -1, [Band(0, 0, -1, 1, 3)])
];

// 数量统一用最小单位的百万分之一，避免反复换算产生浮点误差。
const scale = 1000000;
const limit = 9000000000000000;
int quantity(String input, [int factor = 1]) {
  final s = input.trim();
  require(RegExp(r'^\d{1,10}(\.\d{1,6})?$').hasMatch(s), '数量须为非负数，最多 6 位小数');
  final parts = s.split('.');
  final v = int.parse(parts.first) * scale +
      int.parse((parts.length == 2 ? parts.last : '').padRight(6, '0'));
  require(factor > 0 && factor <= 1000000000 && v <= limit ~/ factor, '数量超出范围');
  return v * factor;
}

String decimal(int n) {
  final v = n.abs();
  return (n < 0 ? '-' : '') +
      (v ~/ scale).toString() +
      ((v % scale) == 0
          ? ''
          : '.${(v % scale).toString().padLeft(6, '0').replaceFirst(RegExp('0+\$'), '')}');
}

Map<String, int> units(RowData p) =>
    Map<String, int>.from(jsonDecode(p['units']));
String amount(int q, Map<String, int> u) {
  final out = <String>[];
  for (final e in u.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value))) {
    final size = e.value * scale;
    if (e.value == 1) {
      if (q != 0 || out.isEmpty) out.add(decimal(q) + e.key);
    } else if (q >= size) {
      out.add((q ~/ size).toString() + e.key);
      q %= size;
    }
  }
  return out.join(' ');
}

int packageSize(RowData p) =>
    p['pack'] == '' ? 0 : units(p)[p['pack']]! * scale;
String stateOf(RowData lot, String now, {String? time}) {
  if (lot['qty'] == 0) return '已归档';
  if (lot['expiry'] == '') return '无到期日';
  if ('$now ${time ?? timeOf(DateTime.now())}'.compareTo(endKey(lot)) >= 0) {
    return '已过期';
  }
  return now.compareTo(lot['critical']) >= 0 ? '临期' : '正常';
}

int byDate(RowData a, RowData b) {
  int c = endKey(a).compareTo(endKey(b));
  return c == 0 ? (a['id'] as int).compareTo(b['id']) : c;
}

int batchId(RowData l) => (l['origin'] ?? 0) == 0 ? l['id'] : l['origin'];
int batchCount(Iterable<RowData> rows) => rows.map(batchId).toSet().length;
const priorities = ['到期时间', '余量', '开封时间'];
Map<int, int> recommend(List<RowData> lots, int need, String now,
    {List<String> order = priorities, String? time}) {
  require(order.length == 3 && order.toSet().containsAll(priorities), '扣减顺序无效');
  final minute = time ?? timeOf(DateTime.now());
  require(need > 0, '请输入消耗数量');
  final sorted = lots
      .where((e) => e['qty'] > 0 && stateOf(e, now, time: minute) != '已过期')
      .toList()
    ..sort((a, b) {
      if ((a['opened'] == '') != (b['opened'] == '')) {
        return a['opened'] == '' ? 1 : -1;
      }
      if (a['opened'] != '') {
        for (final key in order) {
          int c;
          if (key == '余量') {
            c = (a['qty'] as int).compareTo(b['qty']);
          } else if (key == '开封时间') {
            c = cutoff(a['opened'], a['openedTime'] ?? '')
                .compareTo(cutoff(b['opened'], b['openedTime'] ?? ''));
            if (c == 0) {
              c = ((a['openedAt'] ?? 0) as int).compareTo(b['openedAt'] ?? 0);
            }
          } else {
            c = endKey(a).compareTo(endKey(b));
          }
          if (c != 0) return c;
        }
      }
      final c = batchId(a).compareTo(batchId(b));
      if (a['opened'] != '' && c != 0) return c;
      return byDate(a, b);
    });
  final result = <int, int>{};
  for (final l in sorted) {
    final take = min(need, l['qty'] as int);
    if (take > 0) result[l['id']] = take;
    need -= take;
  }
  require(need == 0, '可用库存不足，已跳过过期批次');
  return result;
}

List<RowData> matches(List<RowData> products, RowData draft) {
  String norm(Object? v) =>
      v.toString().trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
  final code = norm(draft['barcode']);
  final same = products
      .where((p) => code.isNotEmpty && norm(p['barcode']) == code)
      .toList();
  if (same.isNotEmpty) return same;
  return products.where((p) {
    final a = norm(p['name']), b = norm(draft['name']);
    return b.isNotEmpty &&
        (a.contains(b) || b.contains(a)) &&
        ['brand', 'spec'].every((k) =>
            norm(p[k]).isEmpty ||
            norm(draft[k]).isEmpty ||
            norm(p[k]) == norm(draft[k]));
  }).toList();
}
