part of 'inventory.dart';

const depths = {'文件夹': 5, '位置': 3, '标签': 2};
List<int> tagsOf(RowData row) =>
    List<int>.from(jsonDecode(row['tags'] ?? '[]'));
const sortOptions = [
  '到期日',
  '到期日倒序',
  '最近添加',
  '名称',
  '剩余库存',
  '生产日期',
  '临期日期',
  '最近更新'
];
const quickActions = [
  '多选',
  '新增批次',
  '消耗',
  '补货',
  '调整',
  '复制',
  '调拨',
  '售出',
  '转让',
  '借出',
  '详情'
];

extension Organization on Inventory {
  int compareRows(RowData a, RowData b, String order, {int? qtyA, int? qtyB}) {
    final p = product(a['pid']), q = product(b['pid']);
    int c = (q['pin'] as int).compareTo(p['pin']);
    if (c != 0) return c;
    switch (order) {
      case '名称':
        c = (p['name'] as String).compareTo(q['name']);
      case '最近添加':
        c = (b['id'] as int).compareTo(a['id']);
      case '最近更新':
        c = (b['updated'] as int).compareTo(a['updated']);
      case '剩余库存':
        c = (qtyA ?? a['qty'] as int).compareTo(qtyB ?? b['qty']);
      default:
        final k = order == '生产日期'
            ? 'made'
            : order == '临期日期'
                ? 'critical'
                : 'expiry';
        final x = a[k] as String, y = b[k] as String;
        if (x == '' || y == '') {
          c = x == y
              ? 0
              : x == ''
                  ? 1
                  : -1;
        } else {
          c = (k == 'expiry'
                  ? endKey(a).compareTo(endKey(b))
                  : x.compareTo(y)) *
              (['到期日倒序', '生产日期'].contains(order) ? -1 : 1);
        }
    }
    return c != 0 ? c : (a['id'] as int).compareTo(b['id']);
  }

  RowData? node(dynamic id) => nodes.where((n) => n['id'] == id).firstOrNull;
  List<RowData> tree(String kind, [int parent = 0]) => [
        for (final n in nodes.where((r) =>
            r['kind'] == kind &&
            r['space'] == space &&
            r['parent'] == parent)) ...[n, ...tree(kind, n['id'])]
      ];
  List<int> ancestors(int id) {
    final out = <int>[];
    while (id != 0 && node(id) != null) {
      require(!out.contains(id), '目录不能成环');
      out.add(id);
      id = node(id)!['parent'];
    }
    return out;
  }

  String path(int? id) =>
      ancestors(id ?? 0).reversed.map((i) => node(i)!['name']).join(' / ');
  String organization(RowData lot) => [
        if (lot['folder'] != defaultFolder) path(lot['folder']),
        path(lot['location']),
        ...tagsOf(lot).map(path)
      ].where((s) => s.isNotEmpty).join(' · ');
  Future<void> saveSetting(String key, Object value) => write((tx) async {
        checkPreference(key, value);
        await tx.insert('setting', {'k': key, 'v': jsonEncode(value)},
            conflictAlgorithm: ConflictAlgorithm.replace);
      });
  List<String> get shortcuts => settings['shortcuts'] == null
      ? [...quickActions]
      : List<String>.from(jsonDecode(settings['shortcuts']!));
  List<String> get searches =>
      List<String>.from(jsonDecode(settings['search$space'] ?? '[]'));
  Future<void> remember(String word) => saveSetting(
      'search$space',
      word.trim().isEmpty
          ? <String>[]
          : {word.trim(), ...searches}.take(15).toList());
  Future<void> saveSpace(String name, {int? id}) => write((tx) async {
        name = name.trim();
        require(
            name.isNotEmpty &&
                !spaces.any((s) =>
                    s['id'] != id &&
                    s['name'].toString().toLowerCase() == name.toLowerCase()),
            '空间名称为空或已存在');
        if (id != null) {
          await tx.update('space', {'name': name},
              where: 'id=?', whereArgs: [id]);
          return;
        }
        final sid = await tx.insert('space', {'name': name});
        final folder = await tx
            .insert('node', {'space': sid, 'kind': '文件夹', 'name': '默认文件夹'});
        await tx.insert('pref', {'k': 'defaultFolder$sid', 'v': folder});
      });
  Future<void> saveNode(String kind, String name,
          {int? id,
          int parent = 0,
          int rule = 0,
          int location = 0,
          List<int> tags = const [],
          int color = 0xff2e7d32}) =>
      write((tx) async {
        name = name.trim();
        final old = node(id);
        require(depths.containsKey(kind) && name.isNotEmpty, '请输入名称');
        if (id != null) {
          require(old?['kind'] == kind && old?['space'] == space, '目录不存在');
        }
        if (parent != 0) {
          require(
              node(parent)?['kind'] == kind && node(parent)?['space'] == space,
              '父级不存在');
        }
        require(
            !nodes.any((r) =>
                r['id'] != id &&
                r['space'] == space &&
                r['kind'] == kind &&
                r['parent'] == parent &&
                r['name'].toString().toLowerCase() == name.toLowerCase()),
            '同级名称已存在');
        if (id == defaultFolder) require(parent == 0, '默认文件夹不可移动');
        final chain = ancestors(parent);
        require(!chain.contains(id), '不能移入自身或子项');
        final descendants = id == null ? <RowData>[] : tree(kind, id);
        int height = 1;
        for (final c in descendants) {
          final h = ancestors(c['id']).indexOf(id!) + 1;
          if (h > height) height = h;
        }
        require(chain.length + height <= depths[kind]!,
            '$kind最多 ${depths[kind]} 层');
        require(rule == 0 || rules.containsKey(rule), '规则不存在');
        require(location == 0 || tree('位置').any((v) => v['id'] == location),
            '位置无效');
        require(tags.every((t) => tree('标签').any((v) => v['id'] == t)), '标签无效');
        final data = {
          'name': name,
          'parent': parent,
          'kind': kind,
          'space': space,
          'color': color,
          'rule': rule,
          'location': location,
          'tags': jsonEncode(tags.toSet().toList())
        };
        if (id == null) {
          await tx.insert('node', data);
        } else {
          await tx.update('node', data, where: 'id=?', whereArgs: [id]);
          if (old!['rule'] != rule) await recalc(tx, rules, defaultId);
        }
      });
  Future<void> reorderNodes(List<int> ids) => write((tx) async {
        for (int i = 0; i < ids.length; i++) {
          await tx.update('node', {'position': i},
              where: 'id=? AND space=?', whereArgs: [ids[i], space]);
        }
      });
  Future<void> removeNode(int id) => write((tx) async {
        final n = node(id);
        require(n?['space'] == space && id != defaultFolder, '默认文件夹不可删除');
        final kind = n!['kind'];
        final dest = kind == '文件夹' ? defaultFolder : n['parent'];
        for (final child in nodes.where((e) => e['parent'] == id)) {
          require(
              !nodes.any((r) =>
                  r['space'] == space &&
                  r['kind'] == kind &&
                  r['parent'] == dest &&
                  r['name'].toString().toLowerCase() ==
                      child['name'].toString().toLowerCase() &&
                  r['id'] != id),
              '目标下有同名子项，请先改名');
          if (kind == '文件夹') {
            for (final v in [child, ...tree(kind, child['id'])]) {
              require(ancestors(v['id']).indexOf(id) < 5, '请先将过深的子项移出');
            }
          }
        }
        await tx.delete('node', where: 'id=?', whereArgs: [id]);
        await tx.update('node', {'parent': dest},
            where: 'parent=?', whereArgs: [id]);
        if (kind == '标签') {
          for (final table in ['lot', 'node']) {
            for (final r in await tx.query(table,
                columns: ['id', 'tags'],
                where: 'space=?',
                whereArgs: [space])) {
              final tags = tagsOf(r);
              if (tags.remove(id)) {
                await tx.update(table, {'tags': jsonEncode(tags)},
                    where: 'id=?', whereArgs: [r['id']]);
              }
            }
          }
        } else if (kind == '位置') {
          for (final table in ['lot', 'node']) {
            await tx.update(table, {'location': 0},
                where: 'location=?', whereArgs: [id]);
          }
        } else {
          await tx.update('lot', {'folder': defaultFolder},
              where: 'folder=?', whereArgs: [id]);
          await recalc(tx, rules, defaultId);
        }
      });
  Future<void> saveList(String name, RowData filter, {int? id}) =>
      write((tx) async {
        require(name.trim().isNotEmpty && filter.isNotEmpty, '名称和条件不能为空');
        require(!lists.any((l) => l['id'] != id && l['name'] == name.trim()),
            '清单重名');
        final row = {
          'space': space,
          'name': name.trim(),
          'criteria': jsonEncode(filter)
        };
        if (id == null) {
          await tx.insert('saved', row);
        } else {
          await tx.update('saved', row,
              where: 'id=? AND space=?', whereArgs: [id, space]);
        }
      });
  Future<void> deleteList(int id) => write((tx) async {
        await tx
            .delete('saved', where: 'id=? AND space=?', whereArgs: [id, space]);
      });
  bool accepts(RowData l, RowData p, RowData f) {
    if (l['space'] != space) return false;
    for (final k in ['folder', 'location']) {
      final selected = f[k] as List?;
      if (selected != null && selected.isNotEmpty) {
        final values = f['direct'] == true ? [l[k]] : ancestors(l[k]);
        if (!values.any(selected.contains)) return false;
      }
    }
    if (f['tags'] != null &&
        !tagsOf(l)
            .any((id) => ancestors(id).any((f['tags'] as List).contains))) {
      return false;
    }
    if (f['state'] != null && !(f['state'] as List).contains(stateOf(l, now))) {
      return false;
    }
    if (f['opened'] == true && l['opened'] == '') return false;
    if (f['pin'] == true && p['pin'] != 1) return false;
    if (f['safe'] == true &&
        threshold(p['id'], prefs['combined'] == 1 ? 0 : space) == null) {
      return false;
    }
    if (f['brand'] != null && p['brand'] != f['brand']) return false;
    if (f['supplier'] != null && l['supplier'] != f['supplier']) return false;
    if (f['channel'] != null && l['source'] != f['channel']) return false;
    if (f['category'] != null && p['category'] != f['category']) return false;
    if (f['source'] != null && !l['source'].toString().contains(f['source'])) {
      return false;
    }
    for (final k in ['bought', 'expiry']) {
      final a = f['${k}From'], b = f['${k}To'];
      if (a != null && (l[k] as String).compareTo(a) < 0) return false;
      if (b != null && (l[k] == '' || (l[k] as String).compareTo(b) > 0)) {
        return false;
      }
    }
    final word = (f['word'] ?? '').toString().toLowerCase().trim();
    return word.isEmpty || (lookup[l['id']] ?? searchText(l, p)).contains(word);
  }

  List<RowData> filtered(RowData f) => lots
      .where((l) =>
          accepts(l, product(l['pid']), f) &&
          (l['qty'] > 0 || f['state'] != null || f['archived'] == true))
      .toList();
  String counts(RowData f) {
    final rows = filtered(f);
    int n(String s) => batchCount(rows.where((l) => stateOf(l, now) == s));
    return '${batchCount(rows)} 批 · 临期 ${n("临期")} · 过期 ${n("已过期")}';
  }

  Map<String, int> totals(Iterable<RowData> rows) {
    final sums = <String, int>{};
    for (final l in rows) {
      final base = units(product(l['pid'])).keys.first;
      sums[base] = (sums[base] ?? 0) + (l['qty'] as int);
    }
    return sums;
  }

  RowData? threshold(int pid, int sid) =>
      bounds.where((b) => b['pid'] == pid && b['space'] == sid).firstOrNull ??
      bounds.where((b) => b['pid'] == pid && b['space'] == 0).firstOrNull;
  Future<void> setThreshold(int pid, int sid, int? low, int high) =>
      write((tx) async {
        require(sid == 0 || sid == space, '空间无效');
        if (low == null) {
          await tx.delete('boundary',
              where: 'pid=? AND space=?', whereArgs: [pid, sid]);
          return;
        }
        require(
            low >= 0 &&
                low <= limit &&
                high >= 0 &&
                high <= limit &&
                (high == 0 || high > low),
            '上下限无效，0 表示不限制');
        await tx.insert(
            'boundary', {'pid': pid, 'space': sid, 'low': low, 'high': high},
            conflictAlgorithm: ConflictAlgorithm.replace);
      });
  List<RowData> breaches(String at, {String? time}) {
    final result = <RowData>[];
    for (final pid in bounds.map((b) => b['pid'] as int).toSet()) {
      final rows = allLots.where((l) => l['pid'] == pid);
      if (rows.isEmpty) continue;
      final scopes = prefs['combined'] == 1
          ? {0}
          : {for (final r in rows) r['space'] as int};
      for (final sid in scopes) {
        final b = threshold(pid, sid);
        if (b == null) continue;
        final total = sumLots(rows.where((l) =>
            (sid == 0 || sid == l['space']) &&
            (prefs['includeExpired'] == 1 ||
                stateOf(l, at, time: time) != '已过期')));
        final side = b['low'] > 0 && total <= b['low']
            ? '需补货'
            : b['high'] > 0 && total >= b['high']
                ? '超上限'
                : '';
        if (side != '') {
          result.add({'pid': pid, 'space': sid, 'side': side, 'qty': total});
        }
      }
    }
    return result;
  }

  Future<List<RowData>> refreshCrossings() async {
    final current = breaches(now);
    await db.transaction((tx) async {
      final old = await tx.query('crossing');
      bool same(RowData a, RowData b) =>
          a['pid'] == b['pid'] &&
          a['space'] == b['space'] &&
          a['side'] == b['side'];
      for (final o in old) {
        if (!current.any((v) => same(v, o))) {
          await tx.delete('crossing',
              where: 'pid=? AND space=?', whereArgs: [o['pid'], o['space']]);
        }
      }
      for (final c in current) {
        final prior = old.where((v) => same(v, c)).firstOrNull;
        if (prior == null) {
          await tx.insert('crossing', {
            'pid': c['pid'],
            'space': c['space'],
            'side': c['side'],
            'seen': 0
          });
        }
        c['seen'] = prior?['seen'] ?? 0;
      }
    });
    return current;
  }

  Future<void> markSeen() => write((tx) async {
        await tx.update('crossing', {'seen': 1});
      });
}
