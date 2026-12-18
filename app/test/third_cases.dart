import 'dart:convert';
import 'dart:io';
import 'package:expiry/backup.dart';
import 'package:expiry/stock_csv.dart';
import 'package:expiry/costs.dart';
import 'package:expiry/calendar_data.dart';
import 'package:crypto/crypto.dart';
import 'dart:typed_data';
import 'package:expiry/domain.dart';
import 'package:expiry/database.dart';
import 'package:expiry/inventory.dart';
import 'package:sqflite/sqflite.dart';

const thirdIds = [
  'language',
  'barcodeFlow',
  'upgrade',
  'rollback',
  'portions',
  'allocate',
  'atomic',
  'clock',
  'cards',
  'priority',
  'backup',
  'damaged',
  'restoreFailure',
  'archive',
  'bin',
  'retention',
  'shared',
  'binRollback',
  'archiveUpgrade',
  'archiveRollback',
  'binBackup',
  'events',
  'month',
  'calc',
  'legacyBackup',
  'costUpgrade',
  'costRollback',
  'costBackup',
  'costOldBackup',
  'costSplit',
  'costCurrencies',
  'costFail',
  'summary',
  'snapshot',
  'flow',
  'statsRange',
  'sales',
  'entryUpgrade',
  'entryRollback',
  'nav',
  'prefs',
  'templates',
  'dateInput',
  'scanPref',
  'maintenance',
  'oldSix',
  'csvLegacy',
  'csvMap',
  'csvRows',
  'csvAtomic',
  'csvRound',
  'csvOpened',
  'csvScope',
  'csvReject',
  'csvPaths',
  'prefsRestore'
];
const milk = {'name': '鲜奶', 'units': '{"ml":1,"盒":250,"箱":3000}', 'pack': '盒'};
void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<void> reject(Future<dynamic> Function() work, {bool sql = false}) async {
  try {
    await work();
  } on FormatException {
    if (!sql) return;
    rethrow;
  } on DatabaseException {
    if (sql) return;
    rethrow;
  }
  throw StateError('意外接受无效操作');
}

Future<void> thirdCase(String id, DatabaseFactory factory, String path) async {
  if (id == 'entryUpgrade' || id == 'entryRollback') {
    final old = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 6,
            onCreate: (db, v) async {
              await createTables(db, 7);
              await upgradeOrganization(db);
              await upgradePortions(db);
              await upgradeArchive(db);
              await upgradeCosts(db);
            }));
    await old
        .insert('product', {...productDefaults(), ...milk, 'capacity': '原容量'});
    await old.insert('lot', {
      ...lotDefaults(),
      'created': 1,
      'updated': 12,
      'pid': 1,
      'qty': scale,
      'source': '原渠道'
    });
    if (id == 'entryRollback') {
      await old.execute('CREATE INDEX bySupplier ON lot(pid)');
    }
    await old.close();
    if (id == 'entryRollback') {
      await reject(() => openStore(factory, path), sql: true);
      final db = await factory.openDatabase(path);
      try {
        check(
            await db.getVersion() == 6 &&
                !(await db.query('lot')).single.containsKey('supplier'),
            'v6 回滚');
      } finally {
        await db.close();
      }
      return;
    }
  }
  if (id == 'costUpgrade' || id == 'costRollback') {
    final old = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 5,
            onCreate: (db, v) async {
              await createTables(db, 7);
              await upgradeOrganization(db);
              await upgradePortions(db);
              await upgradeArchive(db);
            }));
    await old.insert('product', {...productDefaults(), ...milk});
    await old.insert('lot', {
      ...lotDefaults(),
      'created': 1,
      'updated': 12,
      'pid': 1,
      'qty': 500 * scale,
      'price': '0.04'
    });
    if (id == 'costRollback') {
      await old.execute('ALTER TABLE lot ADD COLUMN uses INTEGER DEFAULT 0');
    }
    await old.close();
    if (id == 'costRollback') {
      await reject(() => openStore(factory, path), sql: true);
      final db = await factory.openDatabase(path);
      try {
        final lot = (await db.query('lot')).single;
        check(
            await db.getVersion() == 5 &&
                !(await db.query('product')).single.containsKey('rating') &&
                !lot.containsKey('paid') &&
                lot['price'] == '0.04',
            'v5 回滚');
      } finally {
        await db.close();
      }
      return;
    }
  }
  if (id == 'archiveUpgrade' || id == 'archiveRollback') {
    final old = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 4,
            onCreate: (db, v) async {
              await createTables(db, 7);
              await upgradeOrganization(db);
              await upgradePortions(db);
            }));
    await old.insert('product', {...productDefaults(), ...milk});
    await old.insert('lot',
        {...lotDefaults(), 'created': 1, 'updated': 12, 'pid': 1, 'qty': 0});
    await old.insert(
        'movement', {'pid': 1, 'space': 1, 'action': '消耗', 'delta': -scale});
    if (id == 'archiveRollback') {
      await old.execute('CREATE INDEX retention ON lot(pid)');
    }
    await old.close();
    if (id == 'archiveRollback') {
      await reject(() => openStore(factory, path), sql: true);
      final db = await factory.openDatabase(path);
      try {
        check(
            await db.getVersion() == 4 &&
                !(await db.query('lot')).single.containsKey('deletedAt') &&
                (await db.query('movement')).length == 1,
            'v4 回滚');
      } finally {
        await db.close();
      }
      return;
    }
  }
  if (id == 'upgrade' || id == 'rollback') {
    final old = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 3,
            onCreate: (db, v) async {
              await createTables(db, 7);
              await upgradeOrganization(db);
            }));
    await old.insert('product', {...productDefaults(), ...milk});
    await old.insert('lot', {
      ...lotDefaults(),
      'pid': 1,
      'qty': 500 * scale,
      'opened': today(),
      'created': 1
    });
    await old
        .insert('movement', {'pid': 1, 'space': 1, 'action': '开封', 'delta': 0});
    if (id == 'rollback') {
      await old.execute('ALTER TABLE lot ADD COLUMN expiryTime TEXT');
    }
    await old.close();
    if (id == 'rollback') {
      await reject(() => openStore(factory, path), sql: true);
      final db = await factory.openDatabase(path);
      try {
        final row = (await db.query('lot')).single;
        check(
            await db.getVersion() == 3 &&
                !row.containsKey('origin') &&
                row['qty'] == 500 * scale &&
                (await db.query('movement')).length == 1,
            '迁移失败保留旧表');
      } finally {
        await db.close();
      }
      return;
    }
  }
  final s = Inventory(await openStore(factory, path));
  try {
    await s.load();
    if (id == 'entryUpgrade') {
      check(
          await s.db.getVersion() == 7 &&
              s.lots.single['supplier'] == '' &&
              s.lots.single['source'] == '原渠道' &&
              s.product(1)['capacity'] == '原容量',
          '旧库兼容');
      return;
    }
    if (id == 'nav' || id == 'prefs') {
      check(s.layout('底部导航').join() == '首页日历＋统计我的' && s.option('长按＋') == '手动添加',
          '默认导航');
      await s.saveSetting('底部导航', navItems.reversed.toList());
      await s.saveSetting('快捷菜单', entryActions.skip(1).toList());
      await s.saveSetting('侧栏清单', ['品牌', '来源']);
      await s.saveSetting('单击＋', '手动添加');
      await s.saveSetting('长按＋', '扫码入库');
      await s.saveSetting('主题色', '紫色');
      await s.saveSetting('字号', '大');
      await s.preference('multiLong', 1);
      await reject(() => s.saveSetting('底部导航', ['首页']));
      await reject(() => s.saveSetting('快捷菜单', ['手动添加', '手动添加']));
      await reject(() => s.saveSetting('主题色', '未知'));
      final again = Inventory(s.db);
      await again.load();
      check(
          again.option('主题色') == '紫色' &&
              again.option('字号') == '大' &&
              again.layout('底部导航').first == '我的' &&
              again.option('长按＋') == '扫码入库' &&
              again.layout('快捷菜单').length == 5 &&
              again.layout('侧栏清单').length == 2,
          '重新读取偏好');
      again.dispose();
      await s.resetGestures();
      check(
          s.option('单击＋') == '快捷菜单' &&
              s.option('长按＋') == '手动添加' &&
              s.prefs['multiLong'] == 1 &&
              s.layout('快捷菜单').length == 5,
          '手势不串改');
      return;
    }
    if (id == 'templates') {
      await s.saveTemplate('食品', [...coreFields, '购买日期']);
      await s.saveTemplate('药品', ['批号', ...coreFields]);
      await s.saveTemplate('化妆品', [...coreFields, '开封后保质期']);
      await reject(() => s.saveTemplate('食品', ['名称']));
      await s.save({...milk, 'category': '食品'},
          {'qty': scale, 'code': 'A', 'paid': '1'});
      await s.save(s.product(1), {'qty': scale, 'code': 'B', 'paid': '2'});
      await s.saveTemplate('药品', [...coreFields, '批号']);
      await s.save(s.product(1), {...s.lots.first, 'code': 'A2'});
      check(
          s.entryFields('药品').last == '批号' &&
              s.entryFields('食品').last == '购买日期' &&
              s.entryFields('其他').length == 7 &&
              s.entryFields('化妆品').last == '开封后保质期' &&
              s.lots.last['code'] == 'B' &&
              s.lots.last['paid'] == '2',
          '模板隔离与常驻');
      return;
    }
    if (id == 'dateInput') {
      check(
          inputShortcut('昨天', '2027-01-01') == '2026-12-31' &&
              inputShortcut('上月', '2027-01-01') == '2026-12-' &&
              formatDateDigits('20261216') == '2026-12-16',
          '跨年日期');
      check(
          validDay('${inputShortcut("上月", "2028-03-01")}29') == '2028-02-29' &&
              productionExpiry('2026-12-16', 2, '周', true) ==
                  productionExpiry('2026-12-16', 14, '天', true),
          '跨闰月或周');
      for (final input in ['2026-11-31', '2026-12-', '2027-02-29']) {
        await reject(() async => validDay(input));
      }
      await s.saveSetting('日期快捷选项', ['上月', '昨天']);
      await s.load();
      check(s.layout('日期快捷选项').first == '上月', '顺序');
      return;
    }
    if (id == 'language') {
      check(s.option('语言') == '简体中文', '旧偏好默认语言');
      await s.saveSetting('语言', '繁體中文');
      final fresh = Inventory(s.db);
      await fresh.load();
      check(fresh.option('语言') == '繁體中文', '繁体持久化');
      fresh.dispose();
      await s.saveSetting('语言', 'English');
      await reject(() => s.saveSetting('语言', 'unknown'));
      await reject(() => s.saveSetting('语言', 1));
      check(s.option('语言') == 'English', '非法值不得覆盖');
      return;
    }
    if (id == 'barcodeFlow') {
      const code = '6942209666097';
      final pid =
          await s.save({...milk, 'barcode': code}, {'qty': 1750 * scale});
      final before = (await s.history(pid)).length;
      await s.remember(code);
      check(
          s.filtered({'word': code}).length == 1 &&
              s.filtered({'word': 'ZZINVALID'}).isEmpty &&
              (await s.history(pid)).length == before,
          '扫码搜索不写流水');
      await s.save(s.product(pid), {'qty': 250 * scale});
      await reject(() => s.save(s.product(pid), {'qty': -scale}));
      check(
          sumLots(s.batches(pid)) == 2000 * scale &&
              s.batches(pid).length == 2 &&
              (await s.history(pid)).length == before + 1,
          '只写一笔');
      return;
    }
    if (id == 'scanPref') {
      final profile = {...milk, 'brand': '甲', 'spec': '250 ml'};
      check(
          scanName(profile, '原名') == '鲜奶' &&
              scanName(profile, '品牌和名称') == '甲 鲜奶' &&
              scanName({...profile, 'name': '甲 鲜奶 250 ml'}, '品牌、名称和规格') ==
                  '甲 鲜奶 250 ml',
          '扫码拼接');
      await reject(() async => scanName(profile, '不存在'));
      await s.save(profile, {'qty': 500 * scale});
      await s.saveSetting('常用单位', ['套', '件']);
      await s.saveSetting('扫码提示音', true);
      await reject(() => s.saveSetting('常用单位', ['件', '件']));
      check(
          s.enabled('扫码提示音') &&
              s.favoriteUnits.first == '套' &&
              units(s.product(1))['盒'] == 250 &&
              s.lots.single['qty'] == 500 * scale,
          '旧单位与数量不变');
      return;
    }
    if (id == 'maintenance') {
      await s.save({...milk, 'brand': '甲'},
          {'qty': scale, 'source': '购买渠道', 'supplier': '工厂'});
      final before =
          jsonEncode([s.lots, await s.history(1), s.settings, s.products]);
      await s.rebuildSearch();
      check(
          s.filtered({
                    'supplier': '工厂',
                    'brand': '甲',
                    'channel': '购买渠道'
                  }).length ==
                  1 &&
              s.filtered({'word': '工厂'}).length == 1 &&
              s.filtered({'supplier': '购买渠道'}).isEmpty &&
              jsonEncode(
                      [s.lots, await s.history(1), s.settings, s.products]) ==
                  before,
          '维护与搜索');
      await reject(() => s.db.transaction((tx) async {
            await tx.execute('DROP INDEX bySupplier');
            throw const FormatException('中断');
          }));
      await s.rebuildSearch();
      check(s.filtered({'word': '工厂'}).length == 1, '中断可恢复');
      return;
    }
    if (id == 'csvLegacy') {
      const legacy =
          '牛奶,食品,001,2024/2/29,1,月,2024年3月29日,0,盒,"冷藏,先喝""鲜""\n牛奶",已归档';
      final sheet = CsvSheet(legacy);
      check(sheet.automatic && !sheet.hasHeader, '无表头识别');
      final report = await importCsv(s, sheet.preview(s));
      check(
          report.saved == 1 &&
              s.lots.single['qty'] == 0 &&
              s.lots.single['archivedAt'] > 0 &&
              s.lots.single['made'] == '2024-02-29' &&
              s.lots.single['note'] == '冷藏,先喝"鲜"\n牛奶',
          '旧版引号零库存');
      final again = CsvSheet(stockCsv(s, s.lots));
      check(
          again.header.join() == legacyFields.join() &&
              again.automatic &&
              again.preview(s).single.same,
          '旧版 11 列');
      return;
    }
    if (id == 'csvMap') {
      final sheet = CsvSheet('品名,自定,quantity,无关项\r\n鸡蛋,生鲜,1.25,无');
      check(!sheet.automatic && sheet.mapping.first == '名称', '同义表头');
      sheet.mapping[1] = '名称';
      await reject(() async => sheet.preview(s));
      sheet.mapping[1] = '分类';
      final result =
          await importCsv(s, sheet.preview(s, folder: s.defaultFolder));
      check(
          result.saved == 1 &&
              s.product(1)['category'] == '生鲜' &&
              s.lots.single['folder'] == s.defaultFolder &&
              s.lots.single['qty'] == 1250000,
          '映射归属');
      check((await importCsv(s, sheet.preview(s), skipSame: true)).skipped == 1,
          '勾选跳过');
      check(
          (await importCsv(s, sheet.preview(s))).saved == 1 &&
              s.lots.length == 2,
          '默认不去重');
      return;
    }
    if (id == 'csvRows') {
      final sheet = CsvSheet(
          '名称,生产日期,数量\n第一,2024/2/29,1\n,2024/3/1,1\n坏日期,2025-02-29,1\n数量,,-1\n缺列,\n最后,2026年2月1日,2');
      final result = await importCsv(s, sheet.preview(s));
      check(
          result.saved == 2 &&
              result.errors.keys.join(',') == '3,4,5,6' &&
              s.products.length == 2 &&
              sumLots(s.lots) == 3 * scale,
          '坏行隔离');
      return;
    }
    if (id == 'csvAtomic') {
      await s.db.execute(
          "CREATE TRIGGER failCsv BEFORE INSERT ON movement WHEN NEW.delta=2000000 BEGIN SELECT RAISE(ABORT,'test'); END");
      final result =
          await importCsv(s, CsvSheet('名称,数量\n甲,1\n乙,2\n丙,3').preview(s));
      check(
          result.saved == 2 &&
              result.errors.length == 1 &&
              s.catalog.length == 2 &&
              s.lots.length == 2 &&
              (await s.db.query('movement')).length == 2 &&
              sumLots(s.lots) == 4 * scale,
          '行级回滚');
      return;
    }
    if (id == 'csvRound') {
      await s.save({
        ...milk,
        'rating': 5,
        'barcode': '001',
        'brand': '本地',
        'listPrice': '56.9',
        'description': '="示例"'
      }, {
        'qty': 1234567,
        'made': '2026-12-29',
        'madeTime': '23:10',
        'life': 5,
        'lifeUnit': '小时',
        'precise': 1,
        'supplier': '本地供应',
        'paid': '18.5',
        'currency': 'HKD',
        'uses': 4,
        'note': 'a,b\n"c"'
      });
      final text = stockCsv(s, s.lots, csvFields.toSet());
      check(text.startsWith('\ufeff"名称"') && text.contains("'="), '标记和表格公式保护');
      final rows = CsvSheet(text).preview(s);
      final result = await importCsv(s, rows);
      check(result.saved == 1 && s.lots.length == 2, '完整字段往返 ${result.errors}');
      final row = s.lots.firstWhere((r) => r['pid'] == 2);
      for (final k in [
        'qty',
        'expiry',
        'expiryTime',
        'madeTime',
        'supplier',
        'currency',
        'paid',
        'purchaseQty',
        'uses',
        'note'
      ]) {
        check(row[k] == s.lots.firstWhere((v) => v['pid'] == 1)[k], '往返 $k');
      }
      check(
          s.product(2)['rating'] == 5 &&
              s.product(2)['description'] == '="示例"' &&
              s.product(2)['barcode'] == '001',
          '共享资料往返');
      return;
    }
    if (id == 'csvOpened') {
      final lines = CsvSheet('名称,原到期日,开封日期,开封时间,开封保质期,开封单位,数量\n'
              '鲜奶,2026-12-23,2026-12-19,00:22,24,小时,100\n'
              '酸奶,2026-12-19,2026-12-19,23:59,24,小时,150\n'
              '豆浆,2026-12-23,2026-12-19,18:10,2,天,1\n'
              '错误,2026-12-23,2026-12-19,25:00,24,小时,1\n'
              '缺失,2026-12-23,2026-12-19,,24,小时,1')
          .preview(s);
      final result = await importCsv(s, lines);
      check(result.saved == 3 && result.errors.keys.join(',') == '5,6',
          '原期限按日、开封时刻独立校验 ${result.errors}');
      final csv = stockCsv(s, s.lots, csvFields.toSet());
      final round = CsvSheet(csv).preview(s);
      check(round.length == 3 && round.every((r) => r.error == null), '开封往返');
      final byName = {for (final r in round) r.p['name']: r.l};
      check(
          endKey(byName['鲜奶']!) == '2026-12-20 00:22' &&
              byName['鲜奶']!['qty'] == 100 * scale &&
              endKey(byName['酸奶']!) == '2026-12-19 24:00' &&
              byName['豆浆']!['openedTime'] == '18:10' &&
              byName['豆浆']!['expiryTime'] == '',
          '原到期日封顶与按日开封');
      return;
    }
    if (id == 'csvScope') {
      await s.save(milk, {'qty': scale, 'source': '甲'});
      await s.save(s.product(1), {'qty': 2 * scale, 'source': '乙'});
      final selected = csvScope(s, '来源', [], target: '甲');
      check(
          selected.length == 1 &&
              csvScope(s, '当前筛选', selected).length == 1 &&
              csvScope(s, '文件夹', [], target: s.defaultFolder).length == 2 &&
              csvScope(s, '全部', []).length == 2,
          '导出范围');
      final text = stockCsv(s, selected, {'数量', '名称', '分类'});
      check(text == '\ufeff"名称","分类","数量"\r\n"鲜奶","","1"\r\n', '三列固定顺序');
      return;
    }
    if (id == 'csvReject') {
      for (final raw in ['', '\ufeff', '名称', '未知,品类\n牛奶,乳品', '名称,数量\n"未闭合,1']) {
        await reject(() async => CsvSheet(raw).preview(s));
      }
      await reject(() async => stockCsv(s, []));
      await reject(() async => stockCsv(s, [], {'单位'}));
      final bad = CsvSheet('名称,文件夹,保质期单位\n牛奶,找不到,天\n测试,,世纪').preview(s);
      check(bad.every((v) => v.error != null) && s.lots.isEmpty, '未知归属与错误单位');
      return;
    }
    if (id == 'csvPaths') {
      await s.saveNode('位置', '冰箱');
      final rack = s.tree('位置').single['id'] as int;
      await s.saveNode('位置', '冷藏', parent: rack);
      final box = s.tree('位置').last['id'];
      await s.saveNode('标签', '早餐');
      await s.saveNode('标签', '备用');
      final tags = s.tree('标签').map((n) => n['id']).toList();
      await s.saveNode('文件夹', '乳品');
      final folder = s.tree('文件夹').last['id'];
      await s.save(milk, {
        'qty': scale,
        'period': 3,
        'folder': folder,
        'location': box,
        'tags': jsonEncode(tags)
      });
      check(
          csvScope(s, '位置', [], target: rack).length == 1 &&
              csvScope(s, '标签', [], target: tags.first).length == 1,
          '位置及标签导出');
      final text = stockCsv(s, s.lots, csvFields.toSet());
      check(text.contains('冰箱/冷藏') && text.contains('早餐；备用'), '路径格式');
      final rows = CsvSheet(text).preview(s);
      check(
          rows.single.l['folder'] == folder &&
              rows.single.l['location'] == box &&
              tagsOf(rows.single.l).length == 2 &&
              rows.single.p['pack'] == 'ml',
          '目录与期限往返');
      check(stockCsv(s, s.lots) == stockCsv(s, s.lots, legacyFields.toSet()),
          '旧格式选项保留列顺序');
      check(
          CsvSheet(text)
                  .preview(s, folder: s.defaultFolder)
                  .single
                  .l['folder'] ==
              s.defaultFolder,
          '批量指定文件夹覆盖路径');
      return;
    }
    if (id == 'prefsRestore') {
      final dir = await Directory.systemTemp.createTemp('entry-backup');
      final file = File('${dir.path}/entry.bzq');
      try {
        await s.saveSetting('显示模式', '深色');
        await s.saveSetting('语言', 'English');
        await s.saveTemplate('食品', [...coreFields, '供应商']);
        await s.saveSetting('常用单位', ['杯', '瓶']);
        await s.saveSetting('快捷菜单', ['连续扫码', '手动添加']);
        await s.save(milk, {'qty': scale, 'auto': 0, 'supplier': '商店'},
            rememberMode: true);
        await exportBackup(s, dir, file);
        await s.saveSetting('显示模式', '浅色');
        await s.saveSetting('语言', '简体中文');
        await s.saveTemplate('食品', null);
        await s.save(s.product(1), {...s.lots.single, 'supplier': '修改后'});
        final plan = await BackupPlan.inspect(s, dir, file);
        await plan.restore(s, dir);
        check(
            s.option('显示模式') == '深色' &&
                s.option('语言') == 'English' &&
                s.entryFields('食品').last == '供应商' &&
                s.lots.single['supplier'] == '商店' &&
                s.favoriteUnits.first == '杯' &&
                s.layout('快捷菜单').first == '连续扫码' &&
                s.prefValue('entryAuto', 1) == 0,
            '备份恢复偏好和模板');
      } finally {
        if (await file.exists()) {
          await file.delete();
        }
        await dir.delete();
      }
      return;
    }
    if (id == 'summary' || id == 'snapshot') {
      await s.save({'name': '牛奶', 'category': '饮品', 'units': '{"盒":1}'},
          {'price': '5', 'qty': 2 * scale, 'original': today()});
      await s.save(
          s.product(1), {'qty': 3 * scale, 'original': shift(today(), -1)});
      final rows = s.categoryRows()['饮品']!;
      check(
          rows.length == 2 &&
              s.totals(rows)['盒'] == 5 * scale &&
              inventoryValues(rows)['CNY'] == '10.00' &&
              rows.where((l) => !LotCost(l).priced).length == 1,
          '总览数量、未计价或分类');
      if (id == 'summary') {
        await s.save({'name': '水', 'units': '{"ml":1}'},
            {'qty': 200 * scale, 'paid': '1', 'currency': 'USD'});
        check(
            s.totals(s.lots).length == 2 &&
                s.categoryRows()['未分类']!.single['pid'] == 2 &&
                inventoryValues(s.lots)['USD'] == '1.00',
            '分单位/币种');
        await s.softDelete([s.batches(1).first]);
        check(s.categoryRows()['饮品']!.length == 1, '回收排除');
        return;
      }
      final d = (await s.dailyCounts(30)).single;
      check(d.active == 2 && d.near == 1 && d.expired == 1, '同日刷新覆盖，不能补空白日');
      await s.db.transaction(
          (tx) => captureDay(tx, s.lots, s.spaces, date(shift(today(), -8))));
      check(
          (await s.dailyCounts(7)).length == 1 &&
              (await s.dailyCounts(30)).length == 2,
          '跨周缺省');
      await s.saveSpace('空仓');
      await s.preference('activeSpace', 2);
      check((await s.dailyCounts(30)).single.active == 0, '分空间');
      return;
    }
    if (id == 'flow' || id == 'sales') {
      await s.save({'name': '商品'}, {'qty': 50 * scale});
      for (final a in [
        '消耗',
        '消耗',
        '出库',
        '丢弃',
        '售出',
        '转让',
        '借出',
        '调整',
        '补货',
        '消耗'
      ]) {
        await s.change(1, a, {1: a == '调整' ? 30 * scale : scale});
      }
      await s.undo(1, (await s.history(1)).first['id']);
      await s.saveSpace('二号仓');
      await s.transfer(1, 2, 4 * scale);
      final flow = await s.movementTotals(30);
      check(
          MovementTotals.total(flow.matching('消耗', '件')) == 3 * scale &&
              flow.matching('丢弃', '件').length == 1 &&
              flow.top('消耗', '件').single.value == 3 * scale,
          '出库、消耗、丢弃与撤销');
      check(
          flow.weekly('消耗', '件').values.single.length == 3 &&
              flow.matching('调出', '件').single['delta'] == -4 * scale,
          '按周、调拨不计消耗');
      if (id == 'sales') {
        for (final a in ['借出', '转让', '售出']) {
          check(flow.matching(a, '件').length == 1, '独立 $a');
        }
        await s.preference('activeSpace', 2);
        final incoming = await s.movementTotals(0);
        check(
            incoming.groups.length == 1 &&
                incoming.matching('调入', '件').single['delta'] == 4 * scale,
            '对方仅调入');
      }
      return;
    }
    if (id == 'statsRange') {
      await reject(() async => s.dailyCounts(-1));
      final data = [
        for (int i = 0; i < 980; i++)
          DailyCount(shift('2023-01-01', i), i, 0, 0)
      ];
      final points = compactDays(data);
      check(
          points.length == 90 &&
              points.last.active == 979 &&
              compactDays([]).isEmpty &&
              statsStart('2024-03-01', 7) == '2024-02-24',
          '闰日与降采样');
      return;
    }
    if (id == 'costUpgrade') {
      check(
          await s.db.getVersion() == 7 &&
              inventoryValues(s.lots)['CNY'] == '20.00' &&
              s.lots.single['paid'] == '' &&
              s.product(1)['rating'] == 0,
          '保留旧单价');
      return;
    }
    if (['costBackup', 'costSplit', 'costCurrencies', 'costFail']
        .contains(id)) {
      final p = {
        ...milk,
        'rating': 5,
        'description': '早餐饮品',
        'capacity': '250 ml',
        'spec': '每箱 12 盒',
        'listPrice': '35',
        'listCurrency': 'HKD'
      };
      await s.save(p,
          {'paid': '18.5', 'qty': 500 * scale, 'bought': today(), 'uses': 2});
      if (id == 'costFail') {
        await reject(
            () => s.save({...s.product(1), 'rating': 7}, {'qty': scale}));
        await reject(() =>
            s.save(s.product(1), {'qty': scale, 'paid': '20', 'price': '3'}));
        await reject(() => s.save(s.product(1), {'qty': scale, 'paid': '-2'}));
        await reject(() => s.save(s.product(1), {'qty': scale, 'uses': -1}));
        await reject(() async => s.setCurrencies([]));
        check(
            s.product(1)['rating'] == 5 &&
                s.lots.length == 1 &&
                (await s.history(1)).length == 1,
            '失败不写入');
        return;
      }
      if (id == 'costSplit') {
        await s.change(1, '开封', {1: 250 * scale});
        check(
            inventoryValues(s.lots)['CNY'] == '18.50' &&
                s.lots.where((l) => l['uses'] == 2).length == 1,
            '拆分不重复记价或计次');
        await s.change(1, '消耗', {2: 100 * scale});
        check(
            inventoryValues(s.lots)['CNY'] == '14.80' &&
                LotCost(s.lots.first).unitPrice == '0.037000',
            '按实际余量计价');
        await s.undo(1, (await s.history(1)).first['id']);
        check(inventoryValues(s.lots)['CNY'] == '18.50', '撤销后成本');
        return;
      }
      await s.setCurrencies(['USD', 'CNY']);
      await s
          .save(s.product(1), {'qty': scale, 'paid': '7', 'currency': 'USD'});
      await s.load();
      final values = inventoryValues(s.lots);
      check(
          values.length == 2 &&
              values['USD'] == '7.00' &&
              values['CNY'] == '18.50' &&
              s.preferredCurrencies.first == 'USD',
          '币种分列');
      if (id == 'costCurrencies') return;
      final root = await Directory.systemTemp.createTemp('cost-backup');
      final file = File('${root.path}/test.bzq');
      try {
        await exportBackup(s, root, file);
        await s.setCurrencies(['EUR']);
        await s.save(
            {...s.product(1), 'rating': 1, 'capacity': '其他'}, {'qty': scale});
        final plan = await BackupPlan.inspect(s, root, file);
        await plan.restore(s, root);
        final first = s.lots.firstWhere((l) => l['id'] == 1);
        check(
            p.entries.every((v) => s.product(1)[v.key] == v.value) &&
                s.lots.length == 2 &&
                first['paid'] == '18.5' &&
                first['uses'] == 2 &&
                first['purchaseQty'] == 500 * scale &&
                LotCost(first).perUse == '9.25' &&
                LotCost(first).perDay(today()) == '18.50' &&
                s.preferredCurrencies.first == 'USD' &&
                inventoryValues(s.lots)['USD'] == '7.00',
            '完整备份恢复商品与批次价格');
      } finally {
        if (await file.exists()) await file.delete();
        await root.delete();
      }
      return;
    }
    if (id == 'events' || id == 'month') {
      await s.save({
        'name': '牛奶,"甲"'
      }, {
        'made': '2028-02-29',
        'bought': '2028-03-01',
        'original': '2028-02-29',
        'qty': 2 * scale
      });
      await s.db.update('lot',
          {'created': DateTime(2027, 12, 31, 23, 59).millisecondsSinceEpoch},
          where: 'id=1');
      await s.load();
      final feb = s.eventsOf('2028-02');
      check(
          feb.map((r) => r.kind).toSet().containsAll(['生产', '到期', '临期']) &&
              feb.every((r) => r.when == '2028-02-29'),
          '闰日同日多事件');
      check(
          s.eventsOf('2028-03').single.kind == '购买' &&
              s.eventsOf('2027-12').single.kind == '添加' &&
              s.eventsOf('2028-01').isEmpty,
          '跨年和购入月分离');
      if (id == 'month') {
        for (final w in [1, 6, 7]) {
          await s.preference('weekStart', w);
          check(
              monthOffset(DateTime.utc(2028, 2, 1), w) ==
                      {1: 1, 6: 3, 7: 2}[w] &&
                  s.eventsOf('2028-02').length == feb.length,
              '周起始变更不移日');
        }
        await s.preference('lunar', 1);
        await s.saveSetting('eventTypes', ['购买', '添加']);
        final csv = monthCsv(feb);
        check(
            csv.startsWith('\ufeff') &&
                csv.contains('牛奶,""甲""') &&
                !csv.contains('2028-03') &&
                csv.split('\r\n').length == feb.length + 2,
            'CSV 范围、引号和行数');
        await reject(() async => monthOffset(DateTime.utc(2028, 2, 1), 2));
        await s.load();
        check(s.prefs['lunar'] == 1 && s.eventTypes.contains('添加'), '日历偏好');
      } else {
        await reject(() async => s.eventsOf('2028-13'));
        await s.change(1, '归档', {1: 2 * scale});
        check(
            s.eventsOf('2028-02').every((e) => e.kind != '到期') &&
                s.eventsOf(today().substring(0, 7)).any((e) => e.kind == '归档'),
            '归档排除待办');
        await s.softDelete(s.lots);
        check(s.eventsOf('2028-02').isEmpty && s.eventsOf('2027-12').isEmpty,
            '回收站排除');
        await s.restoreDeleted(s.recycled.single);
        await s.saveSpace('第二空间');
        await s.preference('activeSpace', 2);
        check(s.eventsOf('2028-03').isEmpty, '空间隔离');
      }
      return;
    }
    if (id == 'calc') {
      for (final include in [false, true]) {
        for (final unit in ['天', '周', '月', '年']) {
          final end = productionExpiry('2026-12-17', 2, unit, include);
          check(reverseDates(end, 2, unit, include).contains('2026-12-17'),
              '期限互逆');
        }
      }
      check(reverseDates('2028-02-29', 1, '月', false).length == 3, '月末多解');
      await reject(() async => reverseDates('2026-02-29', 1, '月', true));
      await reject(() async => reverseDates('2028-02-29', 0, '年', true));
      await reject(() async => reverseDates('2026-03-31', 1, '月', false));
      for (int i = 1; i <= 6; i++) {
        await s.rememberCalc({
          'life': i,
          'lifeUnit': '天',
          'made': today(),
          'original': shift(today(), i),
          'inclusive': 0,
          'auto': 1
        });
      }
      await s.load();
      check(
          s.calculations.length == 5 &&
              s.calculations.first['life'] == 6 &&
              s.calculations.last['life'] == 2 &&
              s.lots.isEmpty,
          '历史条数与无写库存');
      return;
    }
    if (['legacyBackup', 'costOldBackup', 'oldSix'].contains(id)) {
      final root = await Directory.systemTemp.createTemp('legacy-backup');
      final file = File('${root.path}/test.bzq');
      await s.save(milk, {'qty': scale});
      await s.change(1, '消耗', {1: scale});
      try {
        await exportBackup(s, root, file);
        final bytes = await file.readAsBytes();
        final data = jsonDecode(utf8.decode(bytes.sublist(44)));
        if (id != 'oldSix') {
          data.remove('daily_stat');
        }
        data['lot'].single.remove('supplier');
        if (id != 'oldSix') {
          for (final name in productInfo.keys) {
            data['product'].single.remove(name);
          }
          for (final name in [
            if (id == 'legacyBackup') ...archiveColumns,
            ...lotInfo.keys
          ]) {
            data['lot'].single.remove(name);
          }
        }
        final body = utf8.encode(jsonEncode(data));
        await file.writeAsBytes([
          ...ascii.encode(id == 'oldSix'
              ? 'BZQ-6.1\n'
              : id == 'legacyBackup'
                  ? 'BZQ-4.1\n'
                  : 'BZQ-5.1\n'),
          ...(ByteData(4)..setUint32(0, body.length)).buffer.asUint8List(),
          ...sha256.convert(body).bytes,
          ...body
        ]);
        await s.change(1, '补货', {1: scale});
        final plan = await BackupPlan.inspect(s, root, file);
        await plan.restore(s, root);
        check(s.recycled.isEmpty && s.archived('最近归档').single['archivedAt'] > 0,
            '旧格式备份恢复');
      } finally {
        if (await file.exists()) await file.delete();
        await root.delete();
      }
      return;
    }
    if (id == 'archiveUpgrade') {
      check(
          await s.db.getVersion() == 7 &&
              s.archived('最近归档').single['archivedAt'] == 12 &&
              s.recycled.isEmpty &&
              (await s.history(1)).length == 1,
          'v4 升级保留归档和活动');
      return;
    }
    if (id == 'upgrade') {
      check(
          await s.db.getVersion() == 7 &&
              !isPortion(s.lots.single) &&
              s.lots.single['qty'] == 500 * scale &&
              (await s.history(1)).length == 1,
          '旧数据不能推测开封份数');
      return;
    }
    final now = today(), later = shift(today(), 7);
    const box = 250 * scale;
    Future<void> undo() async => s.undo(1, (await s.history(1)).first['id']);
    Future<void> consume(Map<int, int> edits) => s.change(1, '消耗', edits);
    RowData row(int lid) => s.lots.singleWhere((e) => e['id'] == lid);
    if (['archive', 'bin', 'retention', 'shared', 'binRollback'].contains(id)) {
      await s.save({...milk, 'photos': '["product-check.jpg"]'},
          {'qty': 2 * box, 'original': later, 'code': 'A1'});
      if (id == 'archive') {
        await s.change(1, '归档', {1: 2 * box});
        check(
            row(1)['archiveQty'] == 2 * box &&
                sumLots(s.lots) == 0 &&
                s.archived('按名称', search: 'A1').length == 1,
            '手动归档');
        await s.softDelete(s.lots);
        await s.restoreDeleted(s.recycled.single);
        check(s.archived('按到期日').single['archiveQty'] == 2 * box, '回收后归档余量');
        await s.restoreArchive(row(1));
        check(row(1)['qty'] == 2 * box && row(1)['archivedAt'] == 0, '原量恢复');
        await consume({1: 2 * box});
        await reject(() => s.restoreArchive(row(1)));
        await s.restoreArchive(row(1), amount: box);
        check(row(1)['qty'] == box && s.archived('最近归档').isEmpty, '用完后必须指定补货量');
      } else if (id == 'bin') {
        await s.change(1, '开封', {1: box});
        await s.setThreshold(1, 0, box, 0);
        await s.preference('combined', 1);
        await s.softDelete([row(2)]);
        check(
            s.lots.length == 1 &&
                s.recycled.single['deletedQty'] == box &&
                s.alerts.length == 1,
            '回收开封份');
        await consume({1: box});
        await undo();
        check(s.recycled.length == 1 && row(1)['qty'] == box, '撤销不覆盖回收站');
        await s.softDelete(s.lots);
        check(
            s.products.isEmpty &&
                s.alerts.isEmpty &&
                s.lots.isEmpty &&
                (await s.activity()).isEmpty,
            '回收站排除');
        final second = s.recycled.singleWhere((r) => r['id'] == 2);
        await s.restoreDeleted(second);
        await reject(() => s.restoreDeleted(second));
        check(
            isPortion(row(2)) &&
                row(2)['qty'] == box &&
                s.product(1)['photos'] == '["product-check.jpg"]',
            '恢复分份与图片');
        await s.restoreDeleted(s.recycled.single);
        check(
            sumLots(s.lots) == 2 * box &&
                (await s.history(1)).any((m) => m['action'] == '开封'),
            '恢复流水');
        await s.softDelete([row(2)]);
        await s.emptyRecycleBin();
        final balance = (await s.history(1))
            .fold<int>(0, (v, m) => v + (m['delta'] as int));
        check(balance == sumLots(s.lots) && balance == box, '清空一份不破坏共享流水余额');
      } else if (id == 'retention') {
        final at = DateTime.now();
        await s.save(s.product(1), {'qty': box});
        await s.softDelete([row(1)], at: at.subtract(const Duration(days: 29)));
        await s.softDelete([row(2)], at: at.subtract(const Duration(days: 31)));
        final first = await s.purgeExpired(at: at);
        check(
            first.isEmpty &&
                s.recycled.single['id'] == 1 &&
                remainingDays(s.recycled.single, at) == 1,
            '清理31天，保留29天');
        await s.purgeExpired(
            at: at.add(const Duration(days: 1, milliseconds: -1)));
        check(s.recycled.length == 1, '30天差1毫秒保留');
        final last = await s.purgeExpired(at: at.add(const Duration(days: 1)));
        check(
            last.single == 'product-check.jpg' &&
                s.recycled.isEmpty &&
                s.catalog.isEmpty &&
                (await s.history(1)).isEmpty,
            '30天清理及级联');
      } else if (id == 'shared') {
        await s.saveSpace('另一个空间');
        await s.transfer(1, 2, box);
        await s.softDelete(s.lots);
        final local = s.recycled.single;
        await s.preference('activeSpace', 2);
        await reject(() => s.restoreDeleted(local));
        check(s.recycled.isEmpty && sumLots(s.lots) == box, '隔离');
        await s.softDelete(s.lots);
        check((await s.emptyRecycleBin()).isEmpty && s.catalog.length == 1,
            '共享图片保留');
        await s.preference('activeSpace', 1);
        await s.restoreDeleted(s.recycled.single);
        check(sumLots(s.lots) == box, '清空仅当前空间');
      } else {
        await s.beginCount('检查');
        await reject(() => s.softDelete(s.lots));
        await s.countStatus(1, '已取消');
        final before = jsonEncode(s.lots);
        await s.db.execute(
            "CREATE TRIGGER failBin BEFORE INSERT ON movement BEGIN SELECT RAISE(ABORT,'rollback'); END");
        await reject(() => s.softDelete(s.lots), sql: true);
        await s.db.execute('DROP TRIGGER failBin');
        await s.load();
        check(
            jsonEncode(s.lots) == before &&
                s.recycled.isEmpty &&
                (await s.history(1)).length == 1,
            '回收失败应回滚');
      }
      return;
    }
    if (['backup', 'damaged', 'restoreFailure', 'binBackup'].contains(id)) {
      final root = await Directory.systemTemp.createTemp('expiry-backup');
      final images = await Directory('${root.path}/images').create();
      final image = File('${images.path}/product-test.jpg');
      final bytes = base64Decode(
          '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAAIAAgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD5/ooooA//2Q==');
      await image.writeAsBytes(bytes);
      final file = File('${root.path}/test.bzq');
      BackupPlan? plan;
      try {
        await s.save({
          ...milk,
          'photos': jsonEncode([image.path])
        }, {
          'qty': 7 * box,
          'original': later,
          'originalTime': '14:30',
          'precise': 1,
          'period': 24,
          'periodUnit': '小时'
        });
        await s.change(1, '开封', {1: 2 * box});
        await consume({2: 150 * scale, 3: 100 * scale});
        await s.save(s.product(1), {'qty': 30 * scale, 'opened': today()});
        await s.saveSetting('cards', {'样式': '画廊'});
        await s.saveSetting('priority', ['余量', '到期时间', '开封时间']);
        await s.saveSpace('其他空间');
        if (id == 'binBackup') {
          await s.softDelete(s.lots);
          await exportBackup(s, images, file);
          await s.restoreDeleted(s.recycled.first);
          plan = await BackupPlan.inspect(s, images, file);
          await plan.restore(s, images);
          check(s.recycled.length == 4 && s.products.isEmpty, '恢复回收站');
          await s.restoreDeleted(s.recycled.first);
          check(await File(jsonDecode(s.product(1)['photos']).single).exists(),
              '恢复后图片可读');
          return;
        }
        final before = jsonEncode(s.lots);
        final history = jsonEncode(await s.history(1));
        await exportBackup(s, images, file);
        final preview = await BackupPlan.inspect(s, images, file);
        await preview.discard();
        check(await images.list().length == 1 && jsonEncode(s.lots) == before,
            '预览取消清除暂存图');
        await s.saveSetting('cards', {});
        await consume({2: scale});
        final changed = jsonEncode(s.lots);
        if (id == 'damaged') {
          final payload = await file.readAsBytes();
          payload[payload.length - 3] ^= 1;
          await file.writeAsBytes(payload);
          await reject(() => BackupPlan.inspect(s, images, file));
          await file.writeAsBytes(payload.take(16).toList());
          await reject(() => BackupPlan.inspect(s, images, file));
          check(jsonEncode(s.lots) == changed && await image.exists(),
              '损坏文件保留原图和库存');
          return;
        }
        plan = await BackupPlan.inspect(s, images, file);
        check(jsonEncode(s.lots) == changed && s.cardMode == '详情', '预览不写入');
        if (id == 'restoreFailure') {
          await s.db.execute(
              "CREATE TRIGGER failRestore BEFORE INSERT ON movement BEGIN SELECT RAISE(ABORT,'rollback'); END");
          await reject(() => plan!.restore(s, images), sql: true);
          await plan.discard();
          await s.load();
          check(
              jsonEncode(s.lots) == changed &&
                  s.cardMode == '详情' &&
                  await image.exists() &&
                  await images.list().length == 1,
              '恢复失败需保留原数据库并清除暂存图片');
          return;
        }
        await plan.restore(s, images);
        check(
            jsonEncode(s.lots) == before &&
                s.priority.first == '余量' &&
                s.cardMode == '画廊' &&
                s.spaces.length == 2 &&
                jsonEncode(await s.history(1)) == history,
            '业务表逐项一致');
        final restored = File(jsonDecode(s.product(1)['photos']).single);
        check(
            restored.path != image.path &&
                base64Encode(await restored.readAsBytes()) ==
                    base64Encode(bytes),
            '图片内容一致');
        check(
            !isPortion(row(4)) &&
                row(1)['expiryTime'] == '14:30' &&
                row(2)['openedTime'] != '',
            '兼容旧批与精确批次');
        await undo();
        check(s.lots.length == 3 && row(2)['qty'] == 100 * scale, '恢复后撤销');
      } finally {
        await plan?.discard();
        await for (final f in images.list()) {
          await f.delete();
        }
        await images.delete();
        if (await file.exists()) await file.delete();
        await root.delete();
      }
      return;
    }
    if (id == 'cards') {
      await s.save(milk, {'qty': 3 * box, 'original': shift(now, -2)});
      await s.save(s.product(1),
          {'qty': 8 * box, 'original': shift(now, 3), 'made': shift(now, -4)});
      await s.save(s.product(1), {'qty': 4 * box, 'original': ''});
      CardData card() => s.describe(s.product(1), s.lots);
      check(
          card().countdown == '最近到期剩余 3 天' &&
              card().quantities == '可用 1 箱｜实际 1 箱 3 盒' &&
              card().fraction != null,
          '混合卡片与最早到期日');
      final timed = [
        for (final l in s.lots) {...l}
      ];
      timed[1].addAll({'expiry': now, 'expiryTime': '10:00'});
      CardData view(String minute) =>
          CardData(milk, timed, now, minute, {'时间单位': '动态'}, '');
      check(
          view('09:59').countdown == '最近到期剩余 1 分钟' &&
              view('10:00').expired.length == 2 &&
              view('10:00').countdown == '无到期日 1 批',
          '最近一批过期切换');
      await s.saveSetting('unit1', '盒');
      await s.saveSetting('cards', {
        '样式': '简洁',
        '简洁': ['名称', '数量', '剩余时间']
      });
      await s.load();
      check(
          card().quantities == '可用 12 盒｜实际 15 盒' &&
              s.fieldsFor(s.cardMode)[1] == '数量' &&
              (await s.history(1)).length == 3,
          '显示不写入流水');
      final u = units(milk);
      check(
          amountWithUnit(3650 * scale, u, '') == '1 箱 2 盒 150 ml' &&
              amountWithUnit(3650 * scale, u, '盒') == '14.6 盒',
          '包装显示');
      await s.change(1, '丢弃', {1: 3 * box});
      check(card().quantities == '12 盒', '无过期数量');
      await undo();
      check(card().available == 12 * box && card().actual == 15 * box, '恢复汇总');
      return;
    }
    if (id == 'priority') {
      final rows = [
        for (final k in [3, 1, 2])
          {
            ...lotDefaults(),
            'id': k,
            'qty': box,
            'opened': now,
            'expiry': later
          }
      ];
      check(recommend(rows, scale, now).keys.single == 1, '稳定排序');
      rows[0]['expiryTime'] = '16:00';
      rows[1]['expiry'] = '';
      check(
          recommend(rows, scale, later, time: '15:59').keys.single == 3 &&
              recommend(rows, scale, later, time: '16:00').keys.single == 2,
          '截止重排');
      await reject(
          () async => recommend(rows, scale, now, order: ['余量', '余量', '开封时间']));
      return;
    }
    if (id == 'portions') {
      await s.save(milk, {'qty': 7 * box, 'original': later});
      await s.change(1, '开封', {1: 2 * box});
      check(
          s.lots.where(isPortion).length == 2 &&
              row(1)['qty'] == 5 * box &&
              sumLots(s.lots) == 7 * box &&
              batchCount(s.lots) == 2,
          '部分开封');
      await consume({2: 150 * scale, 3: 100 * scale});
      check(
          sumLots(s.lots) == 1500 * scale &&
              row(2)['qty'] == 100 * scale &&
              row(3)['qty'] == 150 * scale,
          '分份余量');
      check(
          s.describe(s.product(1), s.lots).breakdown ==
              '未开封 5 盒｜已开封 2 盒，共剩 250 ml',
          '卡片包装');
      await s.saveSetting('cards', {'开封库存': '合并'});
      check(s.describe(s.product(1), s.lots).quantities == '折合 6 盒', '折算包装');
      await consume({2: 100 * scale});
      check(row(2)['qty'] == 0 && sumLots(s.lots) == 1400 * scale, '用完一份');
      await undo();
      check(sumLots(s.lots) == 1500 * scale && row(2)['qty'] == 100 * scale,
          '逐份撤销');
      await reject(() => s.change(1, '补货', {3: box}));
      await reject(() => s.change(1, '开封', {1: scale}));
      await reject(() => s.save({...s.product(1), 'pack': '箱'}, row(1)));
      final old = row(2);
      await s
          .save(s.product(1), {...old, 'made': '', 'original': shift(now, -1)});
      final view = s.describe(s.product(1), s.lots);
      check(
          view.actual == 1500 * scale &&
              view.available == 1400 * scale &&
              !recommend(s.lots, 150 * scale, now).containsKey(2),
          '过期单份不参与自动消耗');
      await undo();
      await s.change(1, '开封', {1: 5 * box});
      check(
          s.lots.length == 7 &&
              s.lots.every(isPortion) &&
              sumLots(s.lots) == 1500 * scale,
          '整批开封');
      await undo();
      check(s.lots.length == 3 && row(1)['opened'] == '', '恢复原批次');
      return;
    }
    if (id == 'clock') {
      for (final inclusive in [true, false]) {
        check(
            deadline('2026-12-16', '23:45', 2, '小时', inclusive: inclusive) ==
                ('2026-12-17', '01:45'),
            '跨天');
      }
      final a = {
        ...lotDefaults(),
        'qty': box,
        'opened': '2026-12-16',
        'openedTime': '10:00',
        'period': 24,
        'periodUnit': '小时',
        'original': '2026-12-20'
      };
      check(
          effectiveEnd(a) == ('2026-12-17', '10:00') &&
              effectiveEnd({
                    ...a,
                    'original': '2026-12-17',
                    'originalTime': '08:30'
                  }) ==
                  ('2026-12-17', '08:30') &&
              effectiveEnd({...a, 'original': '2026-12-16'}) ==
                  ('2026-12-16', ''),
          '截止上限');
      final b = {
        ...a,
        'expiry': '2026-12-17',
        'expiryTime': '10:00',
        'critical': '2026-12-16'
      };
      check(
          stateOf(b, '2026-12-17', time: '09:59') == '临期' &&
              stateOf(b, '2026-12-17', time: '10:00') == '已过期' &&
              stateOf({...b, 'expiryTime': ''}, '2026-12-17', time: '23:59') ==
                  '临期' &&
              stateOf({...b, 'expiryTime': ''}, '2026-12-18', time: '00:00') ==
                  '已过期',
          '分钟边界');
      final c = {
        ...a,
        'made': '2026-12-16',
        'madeTime': '23:45',
        'life': 2,
        'lifeUnit': '小时',
        'opened': '',
        'openedTime': '',
        'precise': 1
      };
      for (final invalid in [
        {'madeTime': ''},
        {'madeTime': '24:00'},
        {'life': 0},
        {'life': -1}
      ]) {
        await reject(() => s.save(milk, {...c, ...invalid}));
      }
      await s.save(milk, c);
      check(s.lots.single['expiryTime'] == '01:45' && s.products.length == 1,
          '小时写入');
      await reject(() =>
          s.save(milk, {'qty': box, 'precise': 1, 'auto': 0, 'original': now}));
      await s.save(milk, {
        'qty': box,
        'precise': 1,
        'auto': 0,
        'original': now,
        'originalTime': '10:00'
      });
      await s.setThreshold(2, s.space, scale, 0);
      check(
          s.breaches(now, time: '09:59').isEmpty &&
              s.breaches(now, time: '10:00').single['qty'] == 0,
          '到期分钟剔除可用库存');
      return;
    }
    for (final (q, offset, stamp) in [
      (150, 2, 1),
      (100, 2, 2),
      (30, 3, 3),
      (50, -1, 4),
      (250, 1, 0)
    ]) {
      await s.save(s.products.isEmpty ? milk : s.product(1), {
        'qty': q * scale,
        'original': shift(now, offset),
        if (stamp > 0) ...{'opened': now, 'portionSize': box, 'openedAt': stamp}
      });
    }
    final plan = recommend(s.lots, 120 * scale, now);
    check(
        plan.keys.join() == '21' &&
            plan[2] == 100 * scale &&
            plan[1] == 20 * scale,
        '推荐顺序');
    if (id == 'atomic') {
      final before = jsonEncode(s.lots);
      await s.db.execute(
          "CREATE TRIGGER failSecond BEFORE INSERT ON lot WHEN NEW.id=1 BEGIN SELECT RAISE(ABORT,'failure'); END");
      await reject(() => consume(plan), sql: true);
      await s.db.execute('DROP TRIGGER failSecond');
      await s.load();
      check(jsonEncode(s.lots) == before && (await s.history(1)).length == 5,
          '第二份写入失败回滚');
      await consume(plan);
      await reject(
          () => s.change(1, '消耗', {1: scale}, expected: {1: 150 * scale}));
      check(
          row(1)['qty'] == 130 * scale &&
              row(2)['qty'] == 0 &&
              (await s.history(1)).length == 6,
          '并发保护');
      await undo();
      check(row(1)['qty'] == 150 * scale && row(2)['qty'] == 100 * scale, '撤销');
      return;
    }
    await s.saveSetting('priority', ['余量', '到期时间', '开封时间']);
    await s.load();
    final alt = recommend(s.lots, 120 * scale, now, order: s.priority);
    check(alt.keys.join() == '32' && alt[2] == 90 * scale, '余量优先');
    await s.saveSetting('priority', ['开封时间', '余量', '到期时间']);
    check(
        recommend(s.lots, 120 * scale, now, order: s.priority).keys.single == 1,
        '开封时间优先');
    await s.saveSetting('priority', priorities);
    await reject(() async => recommend(s.lots, 531 * scale, now));
    await reject(() => consume({1: 151 * scale}));
    await reject(() => consume({4: scale}));
    await reject(() => consume({1: -1}));
    await consume({1: 120 * scale});
    check(row(1)['qty'] == 30 * scale && row(2)['qty'] == 100 * scale, '手动分配');
    await undo();
    await consume(recommend(s.lots, 300 * scale, now, order: s.priority));
    check(
        row(5)['qty'] == 230 * scale &&
            isPortion(row(5)) &&
            sumLots(s.lots) == 280 * scale,
        '自动开封');
  } finally {
    await s.db.close();
  }
}
