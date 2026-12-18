import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'database.dart';
import 'costs.dart';
import 'domain.dart';
part 'organization.dart';
part 'operations.dart';
part 'card_data.dart';
part 'retention.dart';
part 'stat_data.dart';
part 'preferences.dart';

int sumLots(Iterable<RowData> lots) =>
    lots.fold<int>(0, (v, l) => v + (l['qty'] as int));
bool isPortion(RowData l) => (l['portionSize'] ?? 0) > 0;
String lotTitle(RowData l) => isPortion(l)
    ? '批次 #${batchId(l)} · 份 #${l["id"]}'
    : l['code'] == ''
        ? '批次 #${l['id']}'
        : l['code'] + ' · #' + l['id'].toString();

class Inventory extends ChangeNotifier {
  final Database db;
  Inventory(this.db);
  List<RowData> products = [], lots = [], catalog = [], recycled = [];
  List<RowData> allLots = [],
      spaces = [],
      nodes = [],
      lists = [],
      bounds = [],
      alerts = [];
  Map<String, String> settings = {};
  int get space => prefs['activeSpace'] ?? 1;
  String get spaceName => spaceLabel(space);
  String spaceLabel(int id) => spaces.firstWhere((s) => s['id'] == id)['name'];
  int get defaultFolder => prefs['defaultFolder$space']!;
  bool get inclusive => prefs['inclusive'] != 0;
  Map<int, Rule> rules = {};
  Map<String, int> prefs = {};
  String now = today();
  String minute = timeOf(DateTime.now());
  List<String> get preferredCurrencies => List<String>.from(
      jsonDecode(settings['currencies'] ?? '["CNY","HKD","USD","EUR","JPY"]'));
  Future<void> setCurrencies(List<String> codes) {
    validateCurrencies(codes);
    return saveSetting('currencies', codes);
  }

  List<String> get priority => settings['priority'] == null
      ? [...priorities]
      : List<String>.from(jsonDecode(settings['priority']!));
  int get defaultId => prefs['defaultRule']!;
  Rule ruleFor(RowData lot) =>
      rules[lot['rule']] ??
      rules[node(lot['folder'] ?? defaultFolder)?['rule']] ??
      rules[defaultId]!;
  RowData product(int id) => products.firstWhere((p) => p['id'] == id);
  List<RowData> batches(int pid) =>
      lots.where((l) => l['pid'] == pid).toList()..sort(byDate);
  Future<List<RowData>> history(int pid) => db.query('movement',
      where: 'pid=? AND space=?', whereArgs: [pid, space], orderBy: 'id DESC');
  Map<int, String> lookup = {};
  String searchText(RowData l, RowData p) => [
        p['name'],
        p['brand'],
        p['barcode'],
        p['spec'],
        p['category'],
        p['description'],
        l['code'],
        l['note'],
        l['source'],
        l['supplier'],
        l['place'],
        organization(l)
      ].join(' ').toLowerCase();
  Future<void> load() async {
    final all = await db.transaction((tx) async {
      final records = (
        await tx.query('product', orderBy: 'id DESC'),
        await tx.query('lot'),
        await tx.query('rule'),
        await tx.query('pref'),
        await tx.query('space', orderBy: 'id'),
        await tx.query('node', orderBy: 'position,id'),
        await tx.query('saved'),
        await tx.query('boundary'),
        await tx.query('setting')
      );
      await captureDay(tx, records.$2, records.$5, DateTime.now());
      return records;
    });
    catalog = all.$1;
    allLots = all.$2.where((l) => l['deletedAt'] == 0).toList();
    final available = allLots.map((l) => l['pid']).toSet();
    products = catalog.where((p) => available.contains(p['id'])).toList();
    rules = {for (final v in all.$3) v['id'] as int: Rule.read(v)};
    prefs = {for (final r in all.$4) r['k'] as String: r['v'] as int};
    spaces = all.$5;
    nodes = all.$6;
    lists = all.$7.where((r) => r['space'] == space).toList();
    bounds = all.$8;
    settings = {for (final r in all.$9) r['k'] as String: r['v'] as String};
    recycled = all.$2
        .where((l) => l['space'] == space && l['deletedAt'] != 0)
        .toList();
    lots = allLots.where((l) => l['space'] == space).toList();
    now = today();
    minute = timeOf(DateTime.now());
    final byId = {for (final p in products) p['id']: p};
    lookup = {for (final l in lots) l['id']: searchText(l, byId[l['pid']]!)};
    alerts = await refreshCrossings();
    notifyListeners();
  }

  Future<void> write(Future<void> Function(Transaction) fn) async {
    await db.transaction(fn);
    await load();
  }

  Future<void> preference(String key, int value) => write((tx) async {
        if (key.startsWith('defaultFolder')) {
          require(
              key == 'defaultFolder$space' &&
                  node(value)?['kind'] == '文件夹' &&
                  node(value)?['space'] == space &&
                  node(value)?['parent'] == 0,
              '只能设置当前空间的顶层文件夹');
        }
        if (key == 'activeSpace') {
          require(spaces.any((r) => r['id'] == value), '空间不存在');
        }
        await tx.insert('pref', {'k': key, 'v': value},
            conflictAlgorithm: ConflictAlgorithm.replace);
        if (key == 'defaultRule') {
          require(rules.containsKey(value), '规则不存在');
          await recalc(tx, rules, value);
        }
      });
  Future<void> saveRule(Rule r) => write((tx) async {
        r.validate();
        require(r.id != 1 || r.fixed >= 0, '默认固定天数不能改为动态公式');
        require(
            !rules.values.any((a) => a.id != r.id && a.name == r.name.trim()),
            '规则名称已存在');
        if (r.id == 0) {
          await tx.insert('rule', r.data);
        } else {
          await tx.update('rule', r.data, where: 'id=?', whereArgs: [r.id]);
          await recalc(tx, {...rules, r.id: r}, defaultId);
        }
      });
  Future<void> deleteRule(Rule r) => write((tx) async {
        require(!r.builtin && r.id != defaultId, '内置或默认规则不能删除');
        await tx.update('lot', {'rule': 0}, where: 'rule=?', whereArgs: [r.id]);
        await tx.update('node', {'rule': 0},
            where: 'rule=?', whereArgs: [r.id]);
        await tx.delete('rule', where: 'id=?', whereArgs: [r.id]);
        await recalc(tx, rules, defaultId);
      });
  Future<void> recalc(Transaction tx, Map<int, Rule> list, int fallback) async {
    final batch = tx.batch();
    final folders = {
      for (final n in await tx.query('node', where: "kind='文件夹'"))
        n['id']: n['rule']
    };
    for (final l in await tx.query('lot')) {
      final r =
          list[l['rule']] ?? list[folders[l['folder']]] ?? list[fallback]!;
      batch.update(
          'lot',
          {
            'critical': r.critical(
                l['made'] as String, l['expiry'] as String, list[1]!.fixed)
          },
          where: 'id=?',
          whereArgs: [l['id']]);
    }
    await batch.commit(noResult: true);
  }

  Future<void> pin(RowData p) => write((tx) async {
        await tx.update('product', {'pin': 1 - p['pin'] as int},
            where: 'id=?', whereArgs: [p['id']]);
      });
  Future<void> delete(int id) => write((tx) async {
        require(
            (await tx.query('lot',
                    where: 'pid=? AND space<>?',
                    whereArgs: [id, space],
                    limit: 1))
                .isEmpty,
            '其他空间仍有批次，不能删除共享档案');
        require(
            (await tx.rawQuery(
                    "SELECT 1 FROM counted c JOIN audit a ON c.aid=a.id WHERE c.pid=? AND a.status IN ('进行中','已暂停') LIMIT 1",
                    [id]))
                .isEmpty,
            '商品正在盘点，不能删除');
        await tx.delete('product', where: 'id=?', whereArgs: [id]);
      });
  Future<void> storeLot(Transaction tx, RowData l) async {
    l['updated'] = DateTime.now().millisecondsSinceEpoch;
    final sid = l['space'] as int;
    if ((l['deletedAt'] ?? 0) == 0) {
      if (l['qty'] > 0) {
        l['archiveQty'] = 0;
        l['archivedAt'] = 0;
      } else if ((l['archivedAt'] ?? 0) == 0) {
        l['archivedAt'] = l['updated'];
      }
    }
    bool valid(dynamic id, String kind) =>
        node(id)?['space'] == sid && node(id)?['kind'] == kind;
    if (!valid(l['folder'], '文件夹')) l['folder'] = prefs['defaultFolder$sid']!;
    if (!valid(l['location'], '位置')) l['location'] = 0;
    l['tags'] =
        jsonEncode(tagsOf(l).where((id) => valid(id, '标签')).toSet().toList());
    for (final k in ['made', 'opened', 'original', 'bought']) {
      if ((l[k] ?? '') != '') validDay(l[k]);
      final t = l['${k}Time'] ?? '';
      if (t != '') {
        require(l[k] != '', '请先填写日期');
        validTime(t);
      }
    }
    if (l['precise'] == 1 && l['auto'] == 0 && l['original'] != '') {
      validTime(l['originalTime'] ?? '');
    }
    if (l['periodUnit'] == '小时') require(l['period'] > 0, '开封期限须为正小时数');
    if (l['auto'] == 1 && l['lifeUnit'] == '小时') {
      final end = deadline(l['made'], l['madeTime'] ?? '', l['life'], '小时');
      l['original'] = end.$1;
      l['originalTime'] = end.$2;
    }
    if (l['original'] != '' && l['made'] != '') {
      require(
          cutoff(l['original'], l['originalTime'] ?? '')
                  .compareTo('${l["made"]} ${l["madeTime"] ?? ""}') >=
              0,
          '到期时间不能早于生产时间');
    }
    final end = effectiveEnd(l);
    l['expiry'] = end.$1;
    l['expiryTime'] = end.$2;
    if (isPortion(l)) {
      require(l['qty'] <= l['portionSize'], '已开封余量不能超过单份容量，请新增批次');
    }
    if (!rules.containsKey(l['rule'])) l['rule'] = 0;
    l['critical'] =
        ruleFor(l).critical(l['made'], l['expiry'], rules[1]!.fixed);
    require(l['qty'] >= 0 && l['qty'] <= limit, '剩余数量超出范围');
    if (l['id'] == null) {
      l['created'] = DateTime.now().millisecondsSinceEpoch;
      l['id'] = await tx.insert('lot', l);
    } else {
      await tx.insert('lot', l, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<List<RowData>> readLots(Transaction tx, int pid, [int? at]) async => [
        for (final l in await tx.query('lot',
            where: 'pid=? AND space=? AND deletedAt=0',
            whereArgs: [pid, at ?? space]))
          Map<String, dynamic>.from(l)
      ];

  Future<int> log(Transaction tx, int pid, List<RowData> before, String action,
      String detail,
      {int? at, int? peer, Iterable<int>? ids}) async {
    final sid = at ?? space;
    final after = await readLots(tx, pid, sid);
    final total = Sqflite.firstIntValue(
            await tx.rawQuery('SELECT SUM(qty) FROM lot WHERE pid=?', [pid])) ??
        0;
    require(total <= limit, '商品库存超出范围');
    await tx.update('movement', {'prior': null},
        where: 'pid=? AND space=? AND prior IS NOT NULL',
        whereArgs: [pid, sid]);
    final old = {for (final r in before) r['id']: r};
    return tx.insert('movement', {
      'pid': pid,
      'space': sid,
      'peer': peer,
      'affected': jsonEncode(ids?.toList() ??
          [
            for (final r in after)
              if (!mapEquals(old[r['id']], r)) r['id']
          ]),
      'at': DateTime.now().millisecondsSinceEpoch,
      'action': action,
      'detail': detail,
      'prior': jsonEncode(before),
      'delta': sumLots(after) - sumLots(before)
    });
  }

  // 商品资料和批次变更一次提交。修改基本单位会改变既有库存、流水的含义。
  Future<int> save(RowData productData, RowData batch,
      {bool rememberMode = false}) async {
    final p = {...productDefaults(), ...productInfo, ...productData};
    final l = {...lotDefaults(), ...lotInfo, ...batch};
    checkProductInfo(p);
    if (l['paid'] != '' && l['purchaseQty'] == 0 && l['id'] == null) {
      l['purchaseQty'] = l['qty'];
    }
    checkLotInfo(l);
    if (l['id'] == null) {
      l['space'] = space;
      l['folder'] ??= defaultFolder;
      l['inclusive'] ??= inclusive ? 1 : 0;
    }
    require(l['space'] == space, '批次不在当前空间');
    final u = units(p);
    require(p['name'].toString().trim().isNotEmpty, '请填写商品名称');
    require(
        u.isNotEmpty &&
            u.keys.every((s) => s.trim().isNotEmpty) &&
            u.values.where((e) => e == 1).length == 1 &&
            u.values.every((e) => e > 0 && e <= 1000000000),
        '请检查单位与换算关系');
    require(p['pack'] == '' || u.containsKey(p['pack']), '请选择开封单位');
    require(
        l['original'] == '' ||
            l['made'] == '' ||
            days(l['made'], l['original']) >= 0,
        '到期日不能早于生产日期');
    require(l['id'] != null || l['qty'] > 0, '入库数量须大于零');
    await write((tx) async {
      if (p['id'] == null) {
        p['id'] = await tx.insert('product', p);
      } else {
        final old = product(p['id']);
        require(
            units(old).entries.firstWhere((v) => v.value == 1).key ==
                u.entries.firstWhere((v) => v.value == 1).key,
            '已有库存记录，不能更改基础单位');
        if (old['pack'] != p['pack'] || packageSize(old) != packageSize(p)) {
          require(
              (await tx.query('lot',
                      where:
                          'pid=? AND portionSize>0 AND (qty>0 OR archiveQty>0 OR deletedQty>0)',
                      whereArgs: [p['id']],
                      limit: 1))
                  .isEmpty,
              '已有开封份，请先处理余量再改开封单位');
        }
        await tx.update('product', p, where: 'id=?', whereArgs: [p['id']]);
      }
      final pid = p['id'] as int;
      final before = await readLots(tx, pid);
      final isNew = l['id'] == null;
      require(
          isNew ||
              before.any(
                  (v) => v['id'] == l['id'] && v['updated'] == l['updated']),
          '批次已变化，请重新打开');
      l['pid'] = pid;
      await storeLot(tx, l);
      if (rememberMode) {
        await tx.insert(
            'setting', {'k': 'entryAuto', 'v': jsonEncode(l['auto'])},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await log(tx, pid, before, isNew ? '新增入库' : '编辑批次',
          '${lotTitle(l)} · 余 ${amount(l['qty'], u)} ${l["note"]}',
          ids: [l['id']]);
    });
    return p['id'] as int;
  }

  // 每次扣减把涉及批次和流水放在同一事务中，提交前再次检查余量。
  Future<void> change(int pid, String action, Map<int, int> edits,
          {String reason = '', Map<int, int>? expected}) =>
      write((tx) => changeIn(tx, pid, action, edits, reason, expected));
  Future<void> changeIn(Transaction tx, int pid, String action,
      Map<int, int> edits, String reason,
      [Map<int, int>? expected]) async {
    final p = product(pid), u = units(p);
    final size = packageSize(p);
    final before = await readLots(tx, pid);
    final openedAt = DateTime.now();
    final lines = <String>[];
    void markOpen(RowData row, int origin) {
      row.addAll({
        'opened': day(openedAt),
        'openedTime': timeOf(openedAt),
        'openedAt': openedAt.millisecondsSinceEpoch,
        'portionSize': size,
        'origin': origin
      });
    }

    require(edits.isNotEmpty, '请选择批次');
    for (final e in edits.entries) {
      final row = before.where((b) => b['id'] == e.key).firstOrNull;
      require(
          row != null && (expected == null || expected[e.key] == row['qty']),
          '批次不存在或库存已变，请重新核对');
      final l = {...row!};
      final q = e.value;
      final stock = l['qty'] as int;
      require(q >= 0 && (q > 0 || action == '调整') && q <= limit, '数量无效');
      if (action != '补货' && action != '调整') require(q <= stock, '库存不足');
      String extra = '';
      int openedGroup = q == stock ? l['id'] : 0;
      Future<void> separate(int left, bool open) async {
        final child = {
          ...l,
          'qty': left,
          'uses': 0,
          'parent': l['id'],
        }..remove('id');
        if (open) markOpen(child, openedGroup);
        if (!open && isPortion(l)) {
          // 一份被人为拆散，不能把两段都计为完整包装。
          l['portionSize'] = child['portionSize'] = 0;
        }
        await storeLot(tx, child);
        if (open && openedGroup == 0) openedGroup = child['id'];
        extra +=
            ' → ${lotTitle(child)}${open ? ' 已开封' : ''} · 余 ${amount(left, u)}';
      }

      switch (action) {
        case '补货':
          l['qty'] = stock + q;
        case '调整':
          l['qty'] = q;
        case '拆分':
          require(q < stock, '拆分数量须小于当前余量');
          l['qty'] = stock - q;
          await separate(q, false);
        case '开封':
          require(l['opened'] == '' && size > 0, '请先设置开封单位，已开封批次不能再次开封');
          require(q % size == 0 || q == stock, '请选择完整包装数量');
          require((q - 1) ~/ size < 1000, '单次最多开封 1000 份，请分次操作');
          int remaining = q;
          while (remaining > 0) {
            final part = remaining < size ? remaining : size;
            remaining -= part;
            if (q == stock && remaining == 0) {
              l['qty'] = part;
              markOpen(l, l['id']);
            } else {
              l['qty'] -= part;
              await separate(part, true);
            }
          }
        case '丢弃':
        case '出库':
        case '归档':
          require(action != '归档' || q == stock, '整批归档需要清空余量');
          if (action == '归档') l['archiveQty'] = stock;
          l['qty'] = stock - q;
        case '售出':
        case '转让':
        case '借出':
          l['qty'] = stock - q;
        case '消耗':
          require(stateOf(l, day(openedAt), time: timeOf(openedAt)) != '已过期',
              '已过期批次不能消耗，请使用丢弃或调整');
          final left = stock - q;
          if (size > 0 && l['opened'] == '' && q % size != 0 && left > 0) {
            final rest = (size - q % size).clamp(0, left);
            if (rest == left) {
              l['qty'] = left;
              markOpen(l, l['id']);
              extra = ' · 自动开封';
            } else {
              l['qty'] = left - rest;
              await separate(rest, true);
            }
          } else {
            l['qty'] = left;
          }
        default:
          throw const FormatException('不支持的操作');
      }
      await storeLot(tx, l);
      lines.add(
          '${lotTitle(l)} · ${amount(q, u)} · 余 ${amount(l['qty'], u)}$extra');
    }
    if (reason.trim().isNotEmpty) lines.add(reason.trim());
    await log(tx, pid, before, action, lines.join('\n'), ids: {
      ...edits.keys,
      for (final v in await readLots(tx, pid))
        if (!before.any((b) => b['id'] == v['id'])) v['id'] as int
    });
  }

  // 只撤销最后一次库存动作。规则、商品资料与置顶状态不随之回退。
  Future<void> undo(int pid, int expected) => write((tx) async {
        final v = (await tx.query('movement',
                where: 'pid=? AND space=?',
                whereArgs: [pid, space],
                orderBy: 'id DESC',
                limit: 1))
            .first;
        require(v['id'] == expected && v['prior'] != null && v['undone'] == 0,
            '只能撤销最近一次库存操作');
        final targets = [v];
        if (v['peer'] != null) {
          final other = await tx.query('movement',
              where:
                  'id=? AND pid=? AND peer=? AND prior IS NOT NULL AND undone=0',
              whereArgs: [v['peer'], pid, expected]);
          require(other.isNotEmpty, '调拨另一端已有后续操作，不能撤销');
          targets.add(other.single);
        }
        for (final item in targets) {
          final snapshot = jsonDecode(item['prior'] as String) as List;
          require(
              snapshot.isNotEmpty ||
                  item['peer'] != null ||
                  allLots.any((l) => l['pid'] == pid && l['space'] != space),
              '首次建档请使用删除商品');
          await tx.delete('lot',
              where: 'pid=? AND space=? AND deletedAt=0',
              whereArgs: [pid, item['space']]);
          for (final l in snapshot) {
            require(
                l['pid'] == pid && l['space'] == item['space'], '撤销快照与当前范围不符');
            await storeLot(tx, Map<String, dynamic>.from(l));
          }
          await tx.update('movement', {'undone': 1, 'prior': null},
              where: 'id=?', whereArgs: [item['id']]);
          await tx.insert('movement', {
            'pid': pid,
            'at': DateTime.now().millisecondsSinceEpoch,
            'action': '撤销',
            'space': item['space'],
            'affected': item['affected'],
            'detail': item['action'],
            'delta': -(item['delta'] as int)
          });
        }
        final newTotal = Sqflite.firstIntValue(await tx
                .rawQuery('SELECT SUM(qty) FROM lot WHERE pid=?', [pid])) ??
            0;
        require(newTotal <= limit, '撤销后商品库存超出范围');
      });
}
