part of 'inventory.dart';

const retentionTime = Duration(days: 30);
int remainingDays(RowData row, DateTime at) {
  final end = (row['deletedAt'] as int) + retentionTime.inMilliseconds;
  return ((end - at.millisecondsSinceEpoch) / Duration.millisecondsPerDay)
      .ceil()
      .clamp(0, 30);
}

extension Retention on Inventory {
  RowData profile(int id) => catalog.firstWhere((p) => p['id'] == id);
  List<RowData> archived(String order, {String search = ''}) {
    final result = lots
        .where((l) =>
            l['qty'] == 0 &&
            [product(l['pid'])['name'], l['code'], organization(l)]
                .join(' ')
                .toLowerCase()
                .contains(search.trim().toLowerCase()))
        .toList();
    result.sort((a, b) {
      if (order == '按到期日') return byDate(a, b);
      final c = order == '按名称'
          ? (product(a['pid'])['name'] as String)
              .compareTo(product(b['pid'])['name'])
          : (b['archivedAt'] as int).compareTo(a['archivedAt']);
      return c != 0 ? c : (b['id'] as int).compareTo(a['id']);
    });
    return result;
  }

  Future<void> restoreArchive(RowData l, {int? amount}) async {
    require(l['space'] == space && l['qty'] == 0 && l['deletedAt'] == 0,
        '请选择当前空间的归档记录');
    final q = amount ?? l['archiveQty'] as int;
    require(q > 0, '用完的批次请填写补货数量');
    await change(l['pid'], '补货', {l['id']: q},
        expected: {l['id']: 0}, reason: '恢复归档');
  }

  // 归档可走常规撤销。回收和恢复使用独立入口，避免旧快照重新创建已删除的行。
  Future<void> softDelete(Iterable<RowData> rows, {DateTime? at}) =>
      _recycle(rows, false, at ?? DateTime.now());
  Future<void> restoreDeleted(RowData l) => _recycle([l], true, DateTime.now());
  Future<void> _recycle(Iterable<RowData> rows, bool restore, DateTime at) =>
      write((tx) async {
        final targets = rows.toList();
        require(targets.isNotEmpty, '没有要操作的库存');
        final pid = targets.first['pid'] as int;
        require(
            targets.every((l) => l['space'] == space && l['pid'] == pid) &&
                targets.map((r) => r['id']).toSet().length == targets.length,
            '请选择当前空间同一商品的记录');
        require(
            (await tx.query('audit',
                    where: "space=? AND status IN ('进行中','已暂停')",
                    whereArgs: [space],
                    limit: 1))
                .isEmpty,
            '请先完成或取消当前空间的盘点');
        final before = await readLots(tx, pid);
        final originals = await tx
            .query('lot', where: 'pid=? AND space=?', whereArgs: [pid, space]);
        final byId = {for (final row in originals) row['id']: row};
        final ids = <int>[];
        for (final target in targets) {
          final row = byId[target['id']];
          require(
              row != null &&
                  row['updated'] == target['updated'] &&
                  row['qty'] == target['qty'] &&
                  row['deletedAt'] == target['deletedAt'] &&
                  ((row['deletedAt'] != 0) == restore),
              '记录已变化，请刷新后重试');
          final l = Map<String, dynamic>.from(row!);
          if (restore) {
            require(remainingDays(l, at) > 0, '记录保留期已满');
            l['qty'] = l['deletedQty'];
            l['deletedQty'] = 0;
            l['deletedAt'] = 0;
          } else {
            require(at.millisecondsSinceEpoch > 0, '删除时间无效');
            l['deletedAt'] = at.millisecondsSinceEpoch;
            l['deletedQty'] = l['qty'];
            l['qty'] = 0;
          }
          await storeLot(tx, l);
          ids.add(l['id']);
        }
        final mid = await log(tx, pid, before, restore ? '回收站恢复' : '移入回收站',
            '记录 #${ids.join("、#")}',
            ids: ids);
        await tx.update('movement', {'prior': null},
            where: 'id=?', whereArgs: [mid]);
      });

  Future<List<String>> purgeExpired({DateTime? at}) => _purge(
      (at ?? DateTime.now()).subtract(retentionTime).millisecondsSinceEpoch);
  Future<List<String>> emptyRecycleBin() => _purge(null);
  Future<List<String>> _purge(int? cutoff) async {
    final result = await db.transaction((tx) async {
      final rows = await tx.query('lot',
          where: cutoff == null
              ? 'space=? AND deletedAt>0'
              : 'deletedAt>0 AND deletedAt<=?',
          whereArgs: [cutoff ?? space]);
      final files = <String>{};
      // 拆分与调拨的流水可能同时关联多行，最后一条库存移除时才级联清理整个档案。
      for (final pid in rows.map((r) => r['pid'] as int).toSet()) {
        await tx.delete('lot',
            where: cutoff == null
                ? 'pid=? AND space=? AND deletedAt>0'
                : 'pid=? AND deletedAt>0 AND deletedAt<=?',
            whereArgs: [pid, cutoff ?? space]);
        if ((await tx.query('lot', where: 'pid=?', whereArgs: [pid], limit: 1))
            .isEmpty) {
          final p = (await tx.query('product', where: 'id=?', whereArgs: [pid]))
              .single;
          files.addAll(List<String>.from(jsonDecode(p['photos'] as String)));
          await tx.delete('product', where: 'id=?', whereArgs: [pid]);
          await tx.delete('setting', where: 'k=?', whereArgs: ['unit$pid']);
        }
      }
      if (files.isNotEmpty) {
        for (final p in await tx.query('product', columns: ['photos'])) {
          files.removeAll(List<String>.from(jsonDecode(p['photos'] as String)));
        }
      }
      return (rows.length, files.toList());
    });
    if (result.$1 > 0) await load();
    return result.$2;
  }
}
