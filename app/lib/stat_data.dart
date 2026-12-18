part of 'inventory.dart';

const statsWindows = {7: '近 7 天', 30: '近 30 天', 90: '近 90 天', 0: '全部'};
const outbound = {
  '消耗': '消耗',
  '用完': '消耗',
  '出库': '消耗',
  '批量出库': '消耗',
  '丢弃': '丢弃',
  '售出': '售出',
  '借出': '借出',
  '转让': '转让',
  '调出': '调出',
  '调入': '调入'
};

String statsStart(String now, int window) {
  validDay(now);
  require(statsWindows.containsKey(window), '不支持的统计范围');
  return window == 0 ? '' : shift(now, 1 - window);
}

String startOfWeek(String d) => shift(d, 1 - date(d).weekday);
String movementDay(RowData m) =>
    day(DateTime.fromMillisecondsSinceEpoch(m['at']));

class DailyCount {
  final String when;
  final int active, near, expired;
  DailyCount(this.when, this.active, this.near, this.expired);
  factory DailyCount.fromRows(
      Iterable<RowData> rows, String when, String minute) {
    final active = <int>{}, near = <int>{}, expired = <int>{};
    for (final r in rows) {
      if (r['qty'] == 0 || (r['deletedAt'] ?? 0) != 0) continue;
      final id = batchId(r);
      active.add(id);
      final state = stateOf(r, when, time: minute);
      if (state == '已过期') expired.add(id);
      if (state == '临期') near.add(id);
    }
    return DailyCount(
        when, active.length, near.difference(expired).length, expired.length);
  }
}

// 一天内只保存最新一次观测。没有打开应用的日期不生成记录。
Future<void> captureDay(Transaction tx, List<RowData> lots,
    List<RowData> spaces, DateTime at) async {
  final key = day(at);
  final grouped = <int, List<RowData>>{};
  for (final l in lots) {
    if (l['qty'] > 0 && l['deletedAt'] == 0) {
      (grouped[l['space']] ??= []).add(l);
    }
  }
  final batch = tx.batch();
  for (final s in spaces) {
    final rows = grouped[s['id']] ?? <RowData>[];
    final d = DailyCount.fromRows(rows, key, timeOf(at));
    batch.insert(
        'daily_stat',
        {
          'space': s['id'],
          'day': key,
          'active': d.active,
          'near': d.near,
          'expired': d.expired,
          'totals': jsonEncode(inventoryValues(rows))
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }
  await batch.commit(noResult: true);
}

List<DailyCount> compactDays(List<DailyCount> rows) {
  if (rows.length < 2 || days(rows.first.when, rows.last.when) < 90) {
    return rows;
  }
  final weeks = {for (final d in rows) startOfWeek(d.when): d}.values.toList();
  if (weeks.length <= 90) return weeks;
  return [
    for (int i = 0; i < 90; i++) weeks[(i * (weeks.length - 1) / 89).round()]
  ];
}

class MovementTotals {
  final Map<(String, String), List<RowData>> groups = {};
  final Map<int, RowData> products;
  MovementTotals(this.products, Iterable<RowData> rows) {
    for (final row in rows) {
      final kind = outbound[row['action']];
      if (kind == null || row['undone'] == 1 || row['delta'] == 0) continue;
      final unit = units(products[row['pid']]!).keys.first;
      (groups[(kind, unit)] ??= []).add(row);
    }
  }
  List<RowData> matching(String kind, String unit) =>
      groups[(kind, unit)] ?? [];
  Iterable<String> unitNames(String kind) =>
      groups.keys.where((k) => k.$1 == kind).map((k) => k.$2);
  static int total(Iterable<RowData> rows) =>
      rows.fold<int>(0, (n, r) => n + (r['delta'] as int).abs());
  List<MapEntry<int, int>> top(String kind, String unit) {
    final byProduct = <int, int>{};
    for (final m in matching(kind, unit)) {
      byProduct[m['pid']] =
          (byProduct[m['pid']] ?? 0) + (m['delta'] as int).abs();
    }
    return (byProduct.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .take(10)
        .toList();
  }

  Map<String, List<RowData>> weekly(String kind, String unit) {
    final byWeek = <String, List<RowData>>{};
    for (final m in matching(kind, unit)) {
      (byWeek[startOfWeek(movementDay(m))] ??= []).add(m);
    }
    return byWeek;
  }
}

extension StatQueries on Inventory {
  Future<List<DailyCount>> dailyCounts(int window) async {
    final rows = await db.query('daily_stat',
        where: 'space=? AND day>=? AND day<=?',
        whereArgs: [space, statsStart(now, window), now],
        orderBy: 'day');
    return compactDays([
      for (final RowData r in rows)
        DailyCount(r['day'], r['active'], r['near'], r['expired'])
    ]);
  }

  Future<MovementTotals> movementTotals(int window) async => MovementTotals(
      {for (final p in products) p['id']: p},
      await activity(from: statsStart(now, window), to: now));
  Map<String, List<RowData>> categoryRows() {
    final grouped = <String, List<RowData>>{};
    for (final l in lots.where((r) => r['qty'] > 0)) {
      final key = (product(l['pid'])['category'] as String).trim();
      (grouped[key.isEmpty ? '未分类' : key] ??= []).add(l);
    }
    return grouped;
  }
}
