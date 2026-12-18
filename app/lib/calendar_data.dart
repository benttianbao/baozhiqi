import 'dart:convert';
import 'domain.dart';
import 'inventory.dart';

const eventNames = ['临期', '到期', '生产', '购买', '添加', '开封', '归档'];
const weekStart = {1: '周一', 6: '周六', 7: '周日'};
int monthOffset(DateTime first, int weekday) {
  require(first.day == 1 && weekStart.containsKey(weekday), '周起始日无效');
  return (first.weekday - weekday + 7) % 7;
}

String localDay(int ms) => day(DateTime.fromMillisecondsSinceEpoch(ms));

class StockEvent {
  final String when, kind;
  final List<RowData> rows;
  final RowData product;
  StockEvent(this.when, this.kind, this.rows, this.product);
  String get detail => [
        '批次 #${batchId(rows.first)}',
        amount(sumLots(rows), units(product)),
        if (rows.length > 1) '${rows.length} 份',
        if (kind == '到期' && rows.first['expiryTime'] != '')
          rows.first['expiryTime']
      ].join(' · ');
}

String csvText(Iterable<List<String>> rows) {
  String quote(String v) {
    final safe = RegExp(r'^\s*[=+@-]').hasMatch(v) ? "'$v" : v;
    return '"${safe.replaceAll('"', '""')}"';
  }

  return '\ufeff${rows.map((row) => row.map(quote).join(",")).join("\r\n")}\r\n';
}

String monthCsv(Iterable<StockEvent> events) => csvText([
      ['日期', '事件类型', '名称', '详情'],
      for (final e in events) [e.when, e.kind, e.product['name'], e.detail]
    ]);

extension Agenda on Inventory {
  Set<String> get eventTypes =>
      Set<String>.from(jsonDecode(settings['eventTypes'] ?? '["临期","到期"]'));
  List<StockEvent> eventsOf(String month) {
    validDay('$month-01');
    final byKey = <(String, String, int, String), StockEvent>{};
    for (final l in lots) {
      final dates = <String, String>{
        if (l['qty'] > 0) ...{'临期': l['critical'], '到期': l['expiry']},
        '生产': l['made'],
        '购买': l['bought'],
        '开封': l['opened'],
        '添加': localDay(l['created']),
        if (l['archivedAt'] > 0) '归档': localDay(l['archivedAt'])
      };
      for (final e in dates.entries) {
        if (!e.value.startsWith('$month-')) continue;
        final key = (
          e.value,
          e.key,
          batchId(l),
          e.key == '到期' ? l['expiryTime'] as String : ''
        );
        (byKey[key] ??= StockEvent(e.value, e.key, [], product(l['pid'])))
            .rows
            .add(l);
      }
    }
    return byKey.values.toList()
      ..sort((a, b) {
        final c = a.when.compareTo(b.when);
        if (c != 0) return c;
        final k =
            eventNames.indexOf(a.kind).compareTo(eventNames.indexOf(b.kind));
        return k != 0 ? k : byDate(a.rows.first, b.rows.first);
      });
  }

  List<RowData> get calculations =>
      List<RowData>.from(jsonDecode(settings['calc$space'] ?? '[]'));
  Future<void> rememberCalc(RowData r) => saveSetting(
      'calc$space',
      [r, ...calculations.where((v) => jsonEncode(v) != jsonEncode(r))]
          .take(5)
          .toList());
}

// 反推先求候选日，再用与入库一致的规则正向校验。月末截断可能存在多个解。
List<String> reverseDates(String end, int n, String unit, bool inclusive) {
  validDay(end);
  require(n >= 1 && n <= 365000 && ['天', '周', '月', '年'].contains(unit),
      '请输入有效的正整数期限');
  if (unit == '天' || unit == '周') {
    final length = n * (unit == '周' ? 7 : 1);
    require(length <= 365000, '期限超出范围');
    return [shift(end, -length + (inclusive ? 1 : 0))];
  }
  final choices = <String>{};
  for (final offset in [0, if (inclusive && end != '9999-12-31') 1]) {
    try {
      final candidate = shift(shift(end, offset), -n, unit);
      final base = date(candidate);
      final last = DateTime.utc(base.year, base.month + 1, 0).day;
      for (int d = base.day; d <= last; d++) {
        final made = day(DateTime.utc(base.year, base.month, d));
        if (productionExpiry(made, n, unit, inclusive) == end) {
          choices.add(made);
        }
      }
    } on FormatException {
      continue;
    }
  }
  require(choices.isNotEmpty, '该期限没有能正推到此日期的生产日，请核对月末或计日方式');
  return choices.toList()..sort();
}
