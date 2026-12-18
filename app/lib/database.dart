import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'domain.dart';

RowData productDefaults() => {
      'name': '',
      'brand': '',
      'spec': '',
      'category': '',
      'barcode': '',
      'units': '{"件":1}',
      'pack': '',
      'photos': '[]',
      'pin': 0
    };
RowData lotDefaults() => {
      'space': 1,
      'code': '',
      'made': '',
      'life': 0,
      'lifeUnit': '天',
      'auto': 1,
      'original': '',
      'opened': '',
      'period': 0,
      'periodUnit': '天',
      'qty': 0,
      'rule': 0,
      'note': '',
      'price': '',
      'bought': '',
      'source': '',
      'parent': 0,
      'expiry': '',
      'critical': '',
      'place': ''
    };

Future<Database> openStore(DatabaseFactory factory, String path,
    {int lead = 7}) async {
  return factory.openDatabase(path,
      options: OpenDatabaseOptions(
          version: 7,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
          onCreate: (db, _) async {
            await createTables(db, lead);
            await upgradeOrganization(db);
            await upgradePortions(db);
            await upgradeArchive(db);
            await upgradeCosts(db);
            await upgradeEntry(db);
          },
          onUpgrade: (db, old, version) async {
            require(old >= 1 && old <= 6, '不支持的数据库版本');
            if (old == 1) {
              await createTables(db, lead);
              await migrateLegacy(db, lead);
            }
            if (old < 3) await upgradeOrganization(db);
            if (old < 4) await upgradePortions(db);
            if (old < 5) await upgradeArchive(db);
            if (old < 6) await upgradeCosts(db);
            await upgradeEntry(db);
          }));
}

Future<void> upgradeEntry(Database db) async {
  await db
      .execute("ALTER TABLE lot ADD COLUMN supplier TEXT NOT NULL DEFAULT ''");
  await db.execute('CREATE INDEX byBarcode ON product(barcode)');
  await db.execute('CREATE INDEX bySupplier ON lot(space,supplier)');
  require(
      (await db.rawQuery('PRAGMA foreign_key_check')).isEmpty, '录入字段升级关联异常');
}

// 旧单价以基础单位计，原值不变。缺少购入总额时不根据剩余数量猜测原购入量。
Future<void> upgradeCosts(Database db) async {
  for (final column in [
    'rating INTEGER NOT NULL DEFAULT 0',
    'description TEXT NOT NULL DEFAULT \'\'',
    'capacity TEXT NOT NULL DEFAULT \'\'',
    'listPrice TEXT NOT NULL DEFAULT \'\'',
    "listCurrency TEXT NOT NULL DEFAULT 'CNY'"
  ]) {
    await db.execute('ALTER TABLE product ADD COLUMN $column');
  }
  for (final column in [
    "currency TEXT NOT NULL DEFAULT 'CNY'",
    "paid TEXT NOT NULL DEFAULT ''",
    'purchaseQty INTEGER NOT NULL DEFAULT 0',
    'uses INTEGER NOT NULL DEFAULT 0'
  ]) {
    await db.execute('ALTER TABLE lot ADD COLUMN $column');
  }
  await db.execute(
      'CREATE TABLE daily_stat(space INTEGER NOT NULL REFERENCES space(id) ON DELETE CASCADE,day TEXT NOT NULL,active INTEGER NOT NULL,near INTEGER NOT NULL,expired INTEGER NOT NULL,totals TEXT NOT NULL,PRIMARY KEY(space,day))');
  require((await db.rawQuery('PRAGMA foreign_key_check')).isEmpty, '计价升级后关联异常');
}

// 回收记录保留原行和关联。归档与删除独立，库存为零时不会被盘点和提醒读取。
const archiveColumns = ['archivedAt', 'archiveQty', 'deletedAt', 'deletedQty'];
Future<void> upgradeArchive(Database db) async {
  for (final column in archiveColumns) {
    await db.execute(
        'ALTER TABLE lot ADD COLUMN $column INTEGER NOT NULL DEFAULT 0 CHECK($column>=0)');
  }
  await db.execute('UPDATE lot SET archivedAt=updated WHERE qty=0');
  await db.execute('CREATE INDEX retention ON lot(deletedAt,space)');
  require((await db.rawQuery('PRAGMA foreign_key_check')).isEmpty, '升级后关联异常');
}

// 一份使用独立库存行，原批号保存在 origin。旧开封合计没有可推断的份数。
Future<void> upgradePortions(Database db) async {
  for (final column in ['origin', 'portionSize', 'openedAt', 'precise']) {
    await db.execute(
        'ALTER TABLE lot ADD COLUMN $column INTEGER NOT NULL DEFAULT 0');
  }
  for (final column in [
    'madeTime',
    'originalTime',
    'openedTime',
    'expiryTime'
  ]) {
    await db
        .execute("ALTER TABLE lot ADD COLUMN $column TEXT NOT NULL DEFAULT ''");
  }
  require((await db.rawQuery('PRAGMA foreign_key_check')).isEmpty, '分份迁移后关联异常');
}

// 保留 v2 的日期、位置文本和历史快照。新表和旧表变更共用升级事务。
Future<void> upgradeOrganization(Database db) async {
  for (final sql in [
    'CREATE UNIQUE INDEX spaceNames ON space(name COLLATE NOCASE)',
    'ALTER TABLE lot ADD COLUMN inclusive INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE lot ADD COLUMN folder INTEGER NOT NULL DEFAULT 1',
    'ALTER TABLE lot ADD COLUMN location INTEGER NOT NULL DEFAULT 0',
    "ALTER TABLE lot ADD COLUMN tags TEXT NOT NULL DEFAULT '[]'",
    'ALTER TABLE lot ADD COLUMN updated INTEGER NOT NULL DEFAULT 0',
    'UPDATE lot SET updated=created, space=coalesce(space,1)',
    'ALTER TABLE movement ADD COLUMN space INTEGER NOT NULL DEFAULT 1',
    'ALTER TABLE movement ADD COLUMN peer INTEGER',
    "ALTER TABLE movement ADD COLUMN affected TEXT NOT NULL DEFAULT '[]'",
    'CREATE INDEX scopedHistory ON movement(pid,space,id)',
    'CREATE TABLE node(id INTEGER PRIMARY KEY AUTOINCREMENT,space INTEGER NOT NULL REFERENCES space(id),kind TEXT NOT NULL,parent INTEGER NOT NULL DEFAULT 0,name TEXT NOT NULL COLLATE NOCASE,rule INTEGER NOT NULL DEFAULT 0,location INTEGER NOT NULL DEFAULT 0,tags TEXT NOT NULL DEFAULT \'[]\',position INTEGER NOT NULL DEFAULT 0,color INTEGER NOT NULL DEFAULT 4281236786,UNIQUE(space,kind,parent,name))',
    "INSERT INTO node(id,space,kind,name) VALUES(1,1,'文件夹','默认文件夹')",
    'CREATE TABLE saved(id INTEGER PRIMARY KEY AUTOINCREMENT,space INTEGER NOT NULL REFERENCES space(id),name TEXT NOT NULL COLLATE NOCASE,criteria TEXT NOT NULL,UNIQUE(space,name))',
    'CREATE TABLE boundary(pid INTEGER REFERENCES product(id) ON DELETE CASCADE,space INTEGER NOT NULL,low INTEGER NOT NULL,high INTEGER NOT NULL,PRIMARY KEY(pid,space))',
    'CREATE TABLE crossing(pid INTEGER REFERENCES product(id) ON DELETE CASCADE,space INTEGER NOT NULL,side TEXT NOT NULL,seen INTEGER NOT NULL,PRIMARY KEY(pid,space))',
    'CREATE TABLE audit(id INTEGER PRIMARY KEY AUTOINCREMENT,space INTEGER NOT NULL REFERENCES space(id),name TEXT NOT NULL,status TEXT NOT NULL,created INTEGER NOT NULL,finished INTEGER)',
    'CREATE TABLE counted(aid INTEGER REFERENCES audit(id) ON DELETE CASCADE,lid INTEGER NOT NULL,pid INTEGER NOT NULL,name TEXT NOT NULL,unit TEXT NOT NULL,book INTEGER NOT NULL,actual INTEGER,PRIMARY KEY(aid,lid))',
    'CREATE TABLE setting(k TEXT PRIMARY KEY,v TEXT NOT NULL)',
    "INSERT INTO pref(k,v) VALUES('activeSpace',1),('inclusive',1),('defaultFolder1',1)",
  ]) {
    await db.execute(sql);
  }
  require((await db.rawQuery('PRAGMA foreign_key_check')).isEmpty, '升级后关联异常');
}

// 数据与流水同库。数据库版本变更由 sqflite 自带事务保护。
Future<void> createTables(Database db, int lead) async {
  for (final sql in [
    'CREATE TABLE space(id INTEGER PRIMARY KEY,name TEXT NOT NULL)',
    "INSERT INTO space VALUES(1,'默认空间')",
    'CREATE TABLE product(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,brand TEXT,spec TEXT,category TEXT,barcode TEXT,units TEXT NOT NULL,pack TEXT,photos TEXT,pin INTEGER NOT NULL)',
    'CREATE INDEX lookup ON product(barcode)',
    'CREATE TABLE lot(id INTEGER PRIMARY KEY AUTOINCREMENT,pid INTEGER NOT NULL REFERENCES product(id) ON DELETE CASCADE,space INTEGER REFERENCES space(id),code TEXT,made TEXT,life INTEGER,lifeUnit TEXT,auto INTEGER,original TEXT,opened TEXT,period INTEGER,periodUnit TEXT,qty INTEGER NOT NULL CHECK(qty>=0 AND qty<=9000000000000000),rule INTEGER,note TEXT,price TEXT,bought TEXT,source TEXT,parent INTEGER,expiry TEXT,critical TEXT,place TEXT,created INTEGER NOT NULL)',
    'CREATE INDEX perProduct ON lot(pid,space)',
    'CREATE INDEX dates ON lot(expiry,critical)',
    'CREATE TABLE movement(id INTEGER PRIMARY KEY AUTOINCREMENT,pid INTEGER REFERENCES product(id) ON DELETE CASCADE,at INTEGER,action TEXT,detail TEXT,prior TEXT,delta INTEGER,undone INTEGER DEFAULT 0)',
    'CREATE INDEX timeline ON movement(pid,id)',
    'CREATE TABLE rule(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT UNIQUE NOT NULL,fixed INTEGER,bands TEXT)',
    'CREATE TABLE pref(k TEXT PRIMARY KEY,v INTEGER NOT NULL)',
    "INSERT INTO pref VALUES('defaultRule',1),('grouped',1)",
  ]) {
    await db.execute(sql);
  }
  for (final r in templates) {
    await db
        .insert('rule', {'id': r.id, ...r.data, if (r.id == 1) 'fixed': lead});
  }
}

// 原 item 表作为只读迁移底稿保留。不同单位或同名无条码的旧记录不强行合并。
Future<void> migrateLegacy(Database db, int lead) async {
  final rows = await db.query('item', orderBy: 'id');
  final ids = <String, int>{};
  String legacyDate(int ms) =>
      ms <= 0 ? '' : day(DateTime.fromMillisecondsSinceEpoch(ms));
  for (final r in rows) {
    final u = r['unit'] == '' ? '件' : r['unit'] as String;
    final key = jsonEncode([r['barcode'], u, if (r['barcode'] == '') r['id']]);
    final pid = ids[key] ??= await db.insert('product', {
      ...productDefaults(),
      for (final k in ['name', 'category', 'barcode']) k: r[k],
      'units': jsonEncode({u: 1})
    });
    final expiry = legacyDate(r['expiry_date'] as int);
    final made = legacyDate(r['production_date'] as int);
    final q = r['status'] == 0 ? ((r['quantity'] as num) * scale).round() : 0;
    final id = await db.insert('lot', {
      ...lotDefaults(),
      'id': r['id'],
      'pid': pid,
      'made': made,
      'original': expiry,
      'expiry': expiry,
      'auto': 0,
      'critical': Rule(1, '固定天数', lead).critical(made, expiry, lead),
      'life': r['shelf_life_value'],
      'lifeUnit': ['天', '月', '年'][r['shelf_life_unit'] as int],
      'qty': q,
      'note': r['note'],
      'created': r['created_at']
    });
    await db.insert('movement', {
      'pid': pid,
      'at': r['updated_at'],
      'action': '旧版迁入',
      'detail': '批次 #$id · ${['在用', '已用完', '已丢弃'][r['status'] as int]}',
      'delta': q
    });
  }
  require(
      Sqflite.firstIntValue(await db.rawQuery('SELECT count(*) FROM lot')) ==
          rows.length,
      '升级条数不符');
}
