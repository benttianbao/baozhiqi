part of 'inventory.dart';

const cardFields = ['图片', '名称', '剩余时间', '数量', '开封状态', '进度条', '到期日期', '标签'];
const cardModes = ['详情', '简洁', '画廊'];
const compactFields = ['名称', '剩余时间', '数量'];
const cardOptions = {
  '样式': cardModes,
  '倒计时': ['到期', '临期'],
  '时间单位': ['天', '动态'],
  '混合状态': ['同时突出', '过期优先', '未过期优先'],
  '数量显示': ['自动', '仅实际', '仅可用'],
  '开封库存': ['分开', '简化', '合并'],
  '进度条': ['细条', '粗条', '隐藏'],
  '剩余比例': ['隐藏', '显示']
};

String amountWithUnit(int q, Map<String, int> u, String unit) {
  if (u.containsKey(unit)) {
    final f = u[unit]!;
    final v = decimal(q ~/ f);
    return '${q % f == 0 ? "" : "约 "}$v $unit';
  }
  final out = <String>[];
  for (final e in u.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value))) {
    final size = e.value * scale;
    if (e.value == 1) {
      if (q != 0 || out.isEmpty) out.add('${decimal(q)} ${e.key}');
    } else if (q >= size) {
      out.add('${q ~/ size} ${e.key}');
      q %= size;
    }
  }
  return out.join(' ');
}

class CardData {
  final RowData p, options;
  final List<RowData> rows;
  final String now, minute, unit;
  CardData(this.p, this.rows, this.now, this.minute, this.options, this.unit);
  late final u = units(p);
  late final active = rows.where((l) => l['qty'] > 0).toList();
  late final expired =
      active.where((l) => stateOf(l, now, time: minute) == '已过期').toList();
  late final live = active
      .where((l) => stateOf(l, now, time: minute) != '已过期')
      .toList()
    ..sort(byDate);
  late final nearest = live.firstOrNull;
  late final opened = active.where((l) => l['opened'] != '').toList();
  int get count => batchCount(rows);
  int get actual => sumLots(active);
  int get available => sumLots(live);
  String get quantities {
    String fmt(int n) => amountWithUnit(n, u, unit);
    final usable = '可用 ${fmt(available)}', total = '实际 ${fmt(actual)}';
    if (options['数量显示'] == '仅实际') return total;
    if (options['数量显示'] == '仅可用') return usable;
    if (actual != available) return '$usable｜$total';
    if (opened.isNotEmpty && p['pack'] != '' && options['开封库存'] == '合并') {
      return '折合 ${fmt(actual)}';
    }
    if (opened.isNotEmpty && p['pack'] != '') {
      return '实际 ${amountWithUnit(actual, u, unit == '' ? u.keys.first : unit)}';
    }
    return fmt(actual);
  }

  String get breakdown {
    if (opened.isEmpty) return p['pack'] == '' || active.isEmpty ? '' : '未开封';
    final unknown = opened.any((l) => !isPortion(l));
    final left = amountWithUnit(sumLots(opened), u, u.keys.first);
    if (options['开封库存'] == '合并') return unknown ? '未记录分份明细' : '';
    final unopened = actual - sumLots(opened);
    final pack = p['pack'] as String;
    final prefix =
        unopened == 0 ? '' : '未开封 ${amountWithUnit(unopened, u, unit)}｜';
    if (unknown) return '$prefix已开封 $left · 未记录分份明细';
    if (options['开封库存'] == '简化' || pack == '') return '$prefix已开封余 $left';
    return '$prefix已开封 ${opened.length} $pack，共剩 $left';
  }

  String get countdown {
    final l = nearest;
    if (l == null) return active.isEmpty ? '已归档' : '';
    if (l['expiry'] == '') {
      return expired.isEmpty ? '无到期日' : '无到期日 ${batchCount(live)} 批';
    }
    final critical = options['倒计时'] == '临期';
    final d = critical ? l['critical'] : l['expiry'];
    final n = days(now, d);
    if (critical && n <= 0) return '已临期';
    final time = critical ? '' : l['expiryTime'] ?? '';
    final prefix = critical
        ? '距临期'
        : expired.isEmpty
            ? '剩余'
            : '最近到期剩余';
    if (options['时间单位'] == '动态') {
      final mins = n * 1440 +
          (time == '' ? 1440 : clockMinutes(time)) -
          clockMinutes(minute);
      if (mins < 60) return '$prefix $mins 分钟';
      if (mins < 1440) return '$prefix ${mins ~/ 60} 小时 ${mins % 60} 分';
    }
    return n == 0
        ? time == ''
            ? '今天到期'
            : '今天 $time 到期'
        : '$prefix $n 天';
  }

  double? get fraction {
    final l = nearest;
    if (l == null || l['expiry'] == '' || l['made'] == '') return null;
    final length = days(l['made'], l['expiry']) * 1440 +
        clockMinutes(l['expiryTime'] ?? '', 1440) -
        clockMinutes(l['madeTime'] ?? '');
    if (length <= 0) return null;
    final left = days(now, l['expiry']) * 1440 +
        clockMinutes(l['expiryTime'] ?? '', 1440) -
        clockMinutes(minute);
    return (left / length).clamp(0.0, 1.0);
  }
}

int clockMinutes(String t, [int fallback = 0]) => t == ''
    ? fallback
    : int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));

extension Cards on Inventory {
  RowData get cardPrefs => jsonDecode(settings['cards'] ?? '{}');
  String get cardMode => cardPrefs['样式'] ?? '详情';
  List<String> fieldsFor(String mode) => List<String>.from(
      cardPrefs[mode] ?? (mode == '简洁' ? compactFields : cardFields));
  CardData describe(RowData p, List<RowData> rows) => CardData(p, rows, now,
      minute, cardPrefs, jsonDecode(settings['unit${p["id"]}'] ?? '""'));
}
