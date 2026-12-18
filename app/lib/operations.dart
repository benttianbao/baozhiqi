part of 'inventory.dart';

extension Operations on Inventory {
  Future<void> transfer(int lid, int target, int qty) => write((tx) async {
        require(
            target != space && spaces.any((s) => s['id'] == target), '请选择其他空间');
        final src = lots.where((r) => r['id'] == lid).firstOrNull;
        require(src != null, '当前空间无此批次');
        final pid = src!['pid'] as int;
        final from = await readLots(tx, pid),
            to = await readLots(tx, pid, target);
        final row = from.firstWhere((r) => r['id'] == lid);
        require(qty > 0 && qty <= row['qty'] && row['qty'] == src['qty'],
            '调拨数量无效或余量已变');
        final received = {
          ...row,
          'space': target,
          'uses': 0,
          'qty': qty,
          'folder': prefs['defaultFolder$target'],
          'tags': '[]',
          'location': 0,
          'place': '',
          'parent': lid
        }..remove('id');
        if (isPortion(row) && qty < row['qty']) {
          received['portionSize'] = 0;
        }
        await storeLot(tx, {
          ...row,
          if (isPortion(row) && qty < row['qty']) 'portionSize': 0,
          'qty': row['qty'] - qty
        });
        await storeLot(tx, received);
        final detail =
            '$spaceName → ${spaceLabel(target)} · #$lid → #${received["id"]}';
        final out = await log(tx, pid, from, '调出', detail, ids: [lid]);
        final incoming = await log(tx, pid, to, '调入', detail,
            at: target, peer: out, ids: [received['id']]);
        await tx.update('movement', {'peer': incoming},
            where: 'id=?', whereArgs: [out]);
        require(
            sumLots(from) + sumLots(to) ==
                sumLots(await readLots(tx, pid)) +
                    sumLots(await readLots(tx, pid, target)),
            '调拨总量不符');
      });
  Future<void> bulk(Set<int> selection, String operation, int arg) =>
      write((tx) async {
        require(selection.isNotEmpty, '请先选择批次');
        final groups = <int, List<RowData>>{};
        for (final id in selection) {
          final row = lots.where((l) => l['id'] == id).firstOrNull;
          require(row != null, '选择范围不在当前空间');
          (groups[row!['pid']] ??= []).add(row);
        }
        for (final entry in groups.entries) {
          final pid = entry.key;
          final before = await readLots(tx, pid);
          final ids = <int>[];
          for (final original in entry.value) {
            final row = {
              ...before.firstWhere((r) => r['id'] == original['id'])
            };
            require(
                row['updated'] == original['updated'] &&
                    row['qty'] == original['qty'],
                '库存已变化，请重选');
            switch (operation) {
              case '文件夹':
              case '位置':
              case '标签':
              case '移除标签':
                final kind = operation == '移除标签' ? '标签' : operation;
                require(
                    (arg == 0 && kind == '位置') ||
                        tree(kind).any((n) => n['id'] == arg),
                    '目录不存在');
                if (kind == '标签') {
                  final ids = tagsOf(row).toSet();
                  if (operation == '标签') {
                    ids.add(arg);
                  } else {
                    ids.remove(arg);
                  }
                  row['tags'] = jsonEncode(ids.toList());
                } else {
                  row[kind == '文件夹' ? 'folder' : 'location'] = arg;
                }
              case '临期规则':
                require(arg == 0 || rules.containsKey(arg), '临期规则无效');
                row['rule'] = arg;
              case '归档':
                require(row['qty'] > 0, '已归档批次不能再次归档');
                row['archiveQty'] = row['qty'];
                row['qty'] = 0;
              case '补货':
              case '出库':
                require(arg > 0 && arg <= limit, '请输入正确数量');
                if (operation == '出库') require(row['qty'] >= arg, '出库数量超过余量');
                row['qty'] += operation == '补货' ? arg : -arg;
              default:
                throw const FormatException('批量操作无效');
            }
            await storeLot(tx, row);
            ids.add(row['id']);
          }
          await log(tx, pid, before, '批量$operation', '批次 #${ids.join("、#")}',
              ids: ids);
        }
      });
  Future<List<RowData>> activity(
      {String from = '',
      String to = '',
      String action = '',
      String word = '',
      bool all = false}) async {
    final rows = await db.query('movement',
        where: all ? null : 'space=?',
        whereArgs: all ? null : [space],
        orderBy: 'at DESC,id DESC');
    final visible = allLots.map((l) => (l['pid'], l['space'])).toSet();
    return rows.where((r) {
      if (!visible.contains((r['pid'], r['space']))) return false;
      final date = day(DateTime.fromMillisecondsSinceEpoch(r['at'] as int));
      final p = product(r['pid'] as int);
      return date.compareTo(from) >= 0 &&
          (to.isEmpty || date.compareTo(to) <= 0) &&
          (action.isEmpty || r['action'] == action) &&
          [p['name'], p['barcode'], r['action'], r['detail']]
              .join(' ')
              .toLowerCase()
              .contains(word.trim().toLowerCase());
    }).toList();
  }

  Future<List<RowData>> audits() => db.query('audit',
      where: 'space=?', whereArgs: [space], orderBy: 'id DESC');
  Future<List<RowData>> lines(int aid) => db.rawQuery(
      'SELECT c.* FROM counted c JOIN audit a ON c.aid=a.id WHERE a.id=? AND a.space=? ORDER BY c.lid',
      [aid, space]);
  Future<void> beginCount(String name) => write((tx) async {
        require(name.trim().isNotEmpty, '请输入盘点名称');
        require(
            (await tx.query('audit',
                    where: "space=? AND status IN ('进行中','已暂停')",
                    whereArgs: [space]))
                .isEmpty,
            '此空间有未结束的盘点');
        final rows = await tx
            .query('lot', where: 'space=? AND qty>0', whereArgs: [space]);
        require(rows.isNotEmpty, '没有在用库存');
        final id = await tx.insert('audit', {
          'space': space,
          'name': name.trim(),
          'status': '进行中',
          'created': DateTime.now().millisecondsSinceEpoch
        });
        final batch = tx.batch();
        for (final row in rows) {
          final p = product(row['pid'] as int);
          batch.insert('counted', {
            'aid': id,
            'lid': row['id'],
            'pid': p['id'],
            'name': p['name'],
            'unit': units(p).keys.first,
            'book': row['qty']
          });
        }
        await batch.commit(noResult: true);
      });
  Future<void> recordCount(int aid, int lid, int actual, {bool scan = false}) =>
      write((tx) async {
        require(actual >= 0 && actual <= limit, '实盘数无效');
        final ok = await tx.update('counted', {'actual': actual},
            where:
                "aid=? AND lid=? AND aid IN (SELECT id FROM audit WHERE space=? AND status='进行中')${scan ? ' AND actual IS NULL' : ''}",
            whereArgs: [aid, lid, space]);
        require(ok == 1, '批次已录入或盘点已暂停，请手动修改');
      });
  Future<void> countStatus(int aid, String status) => write((tx) async {
        final found = await tx
            .query('audit', where: 'id=? AND space=?', whereArgs: [aid, space]);
        require(found.isNotEmpty, '任务不存在');
        final old = found.single['status'];
        require(
            (old == '进行中' && ['已暂停', '已取消', '已完成'].contains(status)) ||
                (old == '已暂停' && ['进行中', '已取消'].contains(status)),
            '不支持此操作');
        if (status == '已完成') {
          final rows =
              await tx.query('counted', where: 'aid=?', whereArgs: [aid]);
          final active = await tx
              .query('lot', where: 'space=? AND qty>0', whereArgs: [space]);
          final current = {for (final l in active) l['id']: l};
          require(
              rows.length == active.length &&
                  rows.every((r) =>
                      current[r['lid']]?['qty'] == r['book'] &&
                      current[r['lid']]?['pid'] == r['pid']),
              '盘点期间库存已变，请取消后重盘');
          require(rows.every((r) => r['actual'] != null), '仍有未盘点的批次');
          final changes = <int, List<RowData>>{};
          for (final row in rows.where((r) => r['book'] != r['actual'])) {
            (changes[row['pid'] as int] ??= []).add(row);
          }
          for (final entry in changes.entries) {
            final pid = entry.key;
            final before = await readLots(tx, pid);
            final description = <String>[];
            final directions = <String>{};
            for (final r in entry.value) {
              final delta = (r['actual'] as int) - (r['book'] as int);
              final kind = delta > 0 ? '盘盈' : '盘亏';
              directions.add(kind);
              description.add(
                  '#${r["lid"]} $kind ${decimal(delta.abs())}${r["unit"]}');
              await storeLot(tx, {...current[r['lid']]!, 'qty': r['actual']});
            }
            await log(
                tx,
                pid,
                before,
                directions.length == 1 ? directions.single : '盘点差异',
                '${found.single["name"]} · ${description.join("，")}',
                ids: entry.value.map((e) => e['lid'] as int));
          }
        }
        await tx.update(
            'audit',
            {
              'status': status,
              if (status == '已完成' || status == '已取消')
                'finished': DateTime.now().millisecondsSinceEpoch
            },
            where: 'id=?',
            whereArgs: [aid]);
      });
}
