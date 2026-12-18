import 'dart:convert';
import 'package:expiry/database.dart';
import 'package:expiry/domain.dart';
import 'package:expiry/inventory.dart';
import 'package:sqflite/sqflite.dart';

const phaseIds = [
  1,
  2,
  15,
  3,
  4,
  5,
  6,
  7,
  16,
  13,
  17,
  8,
  18,
  19,
  20,
  21,
  22,
  23,
  9,
  10,
  11,
  12,
  24,
  14
];
void check(bool ok, String what) {
  if (!ok) throw StateError(what);
}

Future<void> reject(Future<dynamic> Function() fn) async {
  try {
    await fn();
  } on FormatException {
    return;
  }
  throw StateError('预期拒绝该操作');
}

Future<void> phaseCase(int id, DatabaseFactory factory, String path) async {
  final s = Inventory(await openStore(factory, path));
  try {
    await s.load();
    const box = scale;
    final p = {
      ...productDefaults(),
      'name': '鲜奶',
      'barcode': '12345',
      'category': '冷藏',
      'units': '{"盒":1,"箱":12}',
      'pack': '盒'
    };
    final a = {
      ...lotDefaults(),
      'qty': 2 * box,
      'original': today(),
      'source': '小店',
      'code': 'X'
    };
    final b = {
      ...a,
      'original': shift(today(), 30),
      'qty': 3 * box,
      'code': 'Y'
    };
    final pid = await s.save(p, a);
    final milk = s.product(pid);
    int getId() => s.lots.first['id'];
    final lid = getId();
    Future<void> space(int v) => s.preference('activeSpace', v);
    Future<void> other() async {
      await s.saveSpace('办公室');
      await space(2);
    }

    Future<void> change(String action, int qty) =>
        s.change(pid, action, {lid: qty});
    Future<void> undo() async =>
        s.undo(pid, (await s.history(pid)).first['id']);
    Future<void> add([RowData? data]) async {
      await s.save(milk, data ?? b);
    }

    Future<void> start() async {
      await s.beginCount('库存复核');
    }

    Future<void> end() async {
      await s.countStatus(1, '已完成');
    }

    Future<void> record(int qty) async {
      await s.recordCount(1, lid, qty);
    }

    int total() => sumLots(s.lots);
    switch (id) {
      case 1:
        await other();
        check(
            s.products.single['id'] == pid &&
                s.lots.isEmpty &&
                (await s.history(pid)).isEmpty,
            '隔离');
        await reject(() => change('调整', box));
        await add();
        await reject(() => s.delete(pid));
        await reject(() => s.saveSpace('办公室'));
        await space(1);
        check(total() == 2 * box && s.allLots.length == 2, '共享');
      case 2:
        await s.saveSpace('办公室');
        await reject(() => s.transfer(lid, 2, 3 * box));
        await reject(() => s.transfer(lid, 1, box));
        await s.transfer(lid, 2, box);
        check(total() == box && sumLots(s.allLots) == 2 * box, '守恒');
        await space(2);
        check(
            s.lots.single['folder'] == s.defaultFolder &&
                s.lots.single['original'] == today(),
            '调入');
        await undo();
        check(s.lots.isEmpty && sumLots(s.allLots) == 2 * box, '双撤销');
        await space(1);
        await s.transfer(lid, 2, box);
        await space(2);
        await add();
        await space(1);
        await reject(undo);
      case 3:
      case 5:
        final k = id == 3 ? '文件夹' : '位置';
        int parent = 0, first = 0;
        for (int i = 1; i <= depths[k]!; i++) {
          await s.saveNode(k, '第$i层', parent: parent);
          parent = s.tree(k).last['id'];
          if (i == 1) first = parent;
        }
        await reject(() => s.saveNode(k, '超深', parent: parent));
        await reject(() => s.saveNode(k, '成环', id: first, parent: parent));
        await reject(() => s.saveNode(k, '第1层'));
        await s.bulk({lid}, k, first);
        await s.saveNode(k, '移出', id: parent);
        check(s.ancestors(parent).length == 1, '移动');
        await s.removeNode(first);
        check(
            id == 3
                ? s.lots.single['folder'] == s.defaultFolder
                : s.lots.single['location'] == 0,
            '移除回退');
        await reject(() => s.removeNode(s.defaultFolder));
      case 4:
        await s.saveNode('标签', '甲');
        await s.saveNode('标签', '乙');
        final tags = s.tree('标签').map((r) => r['id'] as int).toList();
        for (final t in tags) {
          await s.bulk({lid}, '标签', t);
        }
        await s.bulk({lid}, '标签', tags.last);
        check(tagsOf(s.lots.single).length == 2, '标签去重');
        await s.removeNode(tags.first);
        check(tagsOf(s.lots.single).single == tags.last, '关联清理');
        await reject(() => s.bulk({lid}, '标签', tags.first));
      case 6:
      case 7:
        await add();
        final f = {
          'word': '12345',
          'source': '店',
          'category': '冷藏',
          'state': ['临期'],
          'expiryTo': today(),
          'folder': [s.defaultFolder]
        };
        check(
            s.filtered(f).single['id'] == lid &&
                s.filtered({...f, 'opened': true}).isEmpty,
            '组合条件');
        await s.saveList('今日', f);
        await reject(() => s.saveList('今日', f));
        await change('调整', 0);
        check(
            s.filtered(jsonDecode(s.lists.single['criteria'])).isEmpty, '动态重算');
        await s.deleteList(s.lists.single['id']);
        check(s.lists.isEmpty, '清单移除');
      case 8:
        await add();
        await s.save({...p, 'name': '酸奶'}, {...a, 'qty': box});
        final ids = s.lots.map((r) => r['id'] as int).toSet();
        await reject(() => s.bulk(ids, '出库', 2 * box));
        check(total() == 6 * box && (await s.activity()).length == 3, '整组回滚');
        await s.saveNode('位置', '冰箱');
        final loc = s.tree('位置').single['id'];
        await s.bulk({lid}, '位置', loc);
        check(
            s.filtered({
                  'location': [loc]
                }).length ==
                1,
            '范围');
        await reject(() => s.bulk({}, '归档', 0));
      case 9:
        await start();
        await reject(start);
        await s.countStatus(1, '已暂停');
        await s.load();
        await reject(() => record(0));
        await s.countStatus(1, '进行中');
        await record(0);
        await s.countStatus(1, '已取消');
        await reject(end);
        check(total() == 2 * box, '取消');
      case 10:
        await start();
        await s.recordCount(1, lid, box, scan: true);
        await reject(() => s.recordCount(1, lid, box, scan: true));
        await record(2 * box);
        await reject(() => record(-1));
        await end();
        check((await s.activity()).length == 1, '重复录入');
      case 11:
        await s.save({...p, 'name': '另一商品'}, b);
        await start();
        await reject(end);
        await record(4 * box);
        await s.recordCount(1, s.lots.last['id'], 0);
        await end();
        check(
            total() == 4 * box &&
                (await s.activity(action: '盘亏')).single['delta'] == -3 * box &&
                (await s.activity(action: '盘盈')).single['delta'] == 2 * box,
            '差异流水');
        await reject(end);
      case 12:
        await start();
        await record(box);
        await add();
        await reject(end);
        check(total() == 5 * box, '账面冲突');
        await s.countStatus(1, '已取消');
        await s.load();
        check(
            day(DateTime.fromMillisecondsSinceEpoch(
                        (await s.audits()).single['finished'])) ==
                    today() &&
                (await s.lines(1)).single['actual'] == box,
            '历史快照');
        await other();
        check((await s.lines(1)).isEmpty, '盘点隔离');
      case 13:
        await change('补货', 2 * box);
        await s.setThreshold(pid, 0, 3 * box, 0);
        await other();
        await add();
        check(s.alerts.single['space'] == 2, '沿用');
        await s.setThreshold(pid, 2, 2 * box, 0);
        await space(1);
        await s.setThreshold(pid, 1, 5 * box, 0);
        check(s.alerts.single['space'] == 1, '自定义');
        await s.preference('combined', 1);
        check(s.alerts.isEmpty, '不相加');
        await s.load();
        await s.preference('combined', 0);
        check(s.alerts.single['space'] == 1, '保留覆盖');
        await s.markSeen();
        await s.load();
        check(s.alerts.single['seen'] == 1, '去重');
        await s.setThreshold(pid, 1, null, 0);
        check(s.alerts.isEmpty, '恢复');
        await s.setThreshold(pid, 0, 4 * box, 0);
        check(s.alerts.single['seen'] == 0, '再次越线');
        await s.setThreshold(pid, 0, box, 4 * box);
        check(s.alerts.single['side'] == '超上限', '上限');
        await reject(() => s.setThreshold(pid, 0, box, box));
      case 15:
        check(s.inclusive, '首次默认');
        for (final t in [
          ('2026-12-16', 1, '天', '2026-12-16', '2026-12-17'),
          ('2026-12-16', 3, '天', '2026-12-18', '2026-12-19'),
          ('2026-01-15', 1, '月', '2026-02-14', '2026-02-15'),
          ('2026-01-01', 1, '年', '2026-12-31', '2027-01-01'),
          ('2026-01-31', 1, '月', '2026-02-28', '2026-02-28'),
          ('2028-01-31', 1, '月', '2028-02-29', '2028-02-29'),
          ('2028-02-29', 1, '年', '2029-02-28', '2029-02-28')
        ]) {
          check(
              productionExpiry(t.$1, t.$2, t.$3, true) == t.$4 &&
                  productionExpiry(t.$1, t.$2, t.$3, false) == t.$5,
              '日期 ${t.$1}');
        }
        await s.preference('inclusive', 0);
        await s.load();
        await add({...b, 'auto': 0});
        check(
            !s.inclusive &&
                s.lots.first['inclusive'] == 1 &&
                s.lots.last['inclusive'] == 0 &&
                s.lots.last['expiry'] == b['original'],
            '旧批次与手填');
        check(
            effective({...b, 'opened': today(), 'period': 2}) ==
                shift(today(), 2),
            '开封期限');
        await reject(() async => productionExpiry(today(), -1, '天', true));
      case 16:
        await add({...b, 'qty': quantity('0.5', units(milk)['箱']!) ~/ 3});
        await s.setThreshold(pid, 0, 3 * box, 0);
        check(total() == 4 * box && s.alerts.isEmpty, '单位合计');
        await change('消耗', box);
        check(s.alerts.single['qty'] == 3 * box, '临界点');
        await change('调整', 0);
        await other();
        await add({...b, 'qty': box});
        await add({...a, 'qty': 3 * box});
        check(s.alerts.single['space'] == 1, '独立空间');
        final tomorrow = shift(today(), 1);
        for (final t in [(0, 0, '2,1'), (0, 1, '2'), (1, 0, '3'), (1, 1, '')]) {
          await s.preference('combined', t.$1);
          await s.preference('includeExpired', t.$2);
          final values = s
              .breaches(tomorrow)
              .map((v) => decimal(v['qty']))
              .toList()
            ..sort();
          check(
              values.join(',') == (t.$3.split(',')..sort()).join(','), '四种组合');
          await reject(() async => recommend(s.lots, 2 * box, tomorrow));
        }
        check(sumLots(s.allLots) == 6 * box, '实存');
      case 17:
        await add();
        check(
            s.totals(s.filtered({}))['盒'] == 5 * box &&
                s.filtered({}).length == 2 &&
                s.products.length == 1,
            '总览');
        await s.save({'name': '其他'}, a);
        check(s.totals(s.lots).length == 2, '异类单位');
        await change('调整', 0);
        check(
            s.filtered({'archived': true}).length == 3 &&
                s.filtered({}).length == 2,
            '归档');
      case 18:
        check(matches(s.products, {'barcode': '12345'}).single['id'] == pid,
            '匹配');
        await add();
        await change('补货', box);
        await reject(() => s.save(milk, {...b, 'qty': 0}));
        check(total() == 6 * box && (await s.history(pid)).length == 3, '入库');
      case 19:
        await add();
        await reject(() => change('归档', box));
        await change('出库', box);
        await reject(() => change('出库', 2 * box));
        await change('归档', box);
        check(
            total() == 3 * box &&
                s.lots.first['qty'] == 0 &&
                (await s.history(pid)).length == 4,
            '定向出库');
      case 20:
        await change('调整', 5 * box);
        check((await s.history(pid)).first['delta'] == 3 * box, '差额');
        await reject(() => change('调整', -1));
        await undo();
        check(total() == 2 * box, '调整撤销');
      case 21:
        await s.save({'name': '其他'}, a);
        await s.change(pid, '开封', {lid: 2 * box}, reason: '早饭');
        await undo();
        check(
            (await s.activity(from: today(), to: today())).length == 4 &&
                (await s.activity(word: '早饭', action: '开封')).single['undone'] ==
                    1 &&
                (await s.activity(to: shift(today(), -1))).isEmpty,
            '日期及备注');
      case 22:
        check(s.shortcuts.first == '多选', '默认长按');
        await s.saveSetting('shortcuts', ['复制', '多选']);
        await s.preference('multiLong', 1);
        await s.load();
        check(
            s.shortcuts.join() == '复制多选' &&
                s.prefs['multiLong'] == 1 &&
                (await s.history(pid)).length == 1,
            '快捷设置');
      case 23:
        for (final k in ['售出', '借出', '转让']) {
          await reject(() => change(k, 3 * box));
          await change(k, box);
          check((await s.activity(action: k)).single['delta'] == -box, '分类扣减');
          await undo();
          check(total() == 2 * box, '恢复');
        }
        check((await s.activity(action: '消耗')).isEmpty, '独立分类');
      case 24:
        await add();
        await add({...b, 'original': ''});
        await s.remember('甲');
        await s.remember('乙');
        await s.remember('甲');
        check(s.searches.join() == '甲乙', '去重');
        for (final k in sortOptions) {
          final sorted = [...s.lots]..sort((a, b) => s.compareRows(a, b, k));
          if (k.startsWith('到期日')) check(sorted.last['expiry'] == '', '空日期');
        }
        await s.remember('');
        check(s.searches.isEmpty && s.filtered({'word': '12345'}).length == 3,
            '扫码搜索');
        final fresh =
            await s.save({'name': '置顶', 'pin': 1}, {...b, 'made': today()});
        for (final k in sortOptions) {
          final sorted = [...s.lots]..sort((a, b) => s.compareRows(a, b, k));
          check(sorted.first['pid'] == fresh, '置顶优先');
          final c = s.compareRows(s.lots.first, {...s.lots.first, 'id': 99}, k);
          check(k == '最近添加' ? c > 0 : c < 0, '$k 排序次序');
        }
      case 14:
        await add();
        await s.saveSpace('办公室');
        await s.transfer(lid, 2, box);
        await change('售出', box);
        await undo();
        await start();
        await record(box);
        await s.recordCount(1, s.lots.last['id'], 4 * box);
        await end();
        check(
            (await s.db.rawQuery('PRAGMA integrity_check'))
                    .single
                    .values
                    .first ==
                'ok',
            '完整性');
    }
    for (final scope in s.spaces) {
      for (final product in s.products) {
        final balance = (await s.activity(all: true))
            .where(
                (m) => m['pid'] == product['id'] && m['space'] == scope['id'])
            .fold<int>(0, (v, m) => v + (m['delta'] as int));
        check(
            balance ==
                sumLots(s.allLots.where((l) =>
                    l['space'] == scope['id'] && l['pid'] == product['id'])),
            '流水余额');
      }
    }
    check((await s.db.rawQuery('PRAGMA foreign_key_check')).isEmpty, '外键');
  } finally {
    await s.db.close();
    s.dispose();
  }
}
