import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import 'domain.dart';
import 'costs.dart';
import 'database.dart';
import 'calendar_data.dart';
import 'inventory.dart';

// 只处理当前应用的业务表。压缩图单独逐张读写，不打包绝对路径、系统授权或原始旧表。
const _tables = [
  'space',
  'rule',
  'pref',
  'setting',
  'node',
  'saved',
  'product',
  'lot',
  'movement',
  'boundary',
  'crossing',
  'audit',
  'counted',
  'daily_stat'
];
const _magic = 'BZQ-7.1\n';
const _maxData = 64 * 1024 * 1024;
const _maxPhoto = 16 * 1024 * 1024;
List<dynamic> _photos(RowData p) => jsonDecode(p['photos']);
bool _owned(File file, Directory dir) =>
    file.absolute.parent.path == dir.absolute.path &&
    RegExp(r'^product-[a-zA-Z0-9_-]+\.jpg$')
        .hasMatch(file.uri.pathSegments.last);

Future<void> _block(RandomAccessFile output, List<int> bytes, int limit) async {
  require(bytes.isNotEmpty && bytes.length <= limit, '单个数据块过大或为空');
  await output.writeFrom(
      (ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List());
  await output.writeFrom(sha256.convert(bytes).bytes);
  await output.writeFrom(bytes);
}

Future<Uint8List> _read(RandomAccessFile input, int limit) async {
  final n = await input.read(4);
  require(n.length == 4, '备份文件不完整');
  final size = ByteData.sublistView(n).getUint32(0);
  require(size > 0 && size <= limit, '备份长度异常');
  final digest = await input.read(32);
  final data = await input.read(size);
  require(data.length == size && sha256.convert(data) == Digest(digest),
      '备份校验失败，数据未修改');
  return data;
}

Future<void> exportBackup(Inventory s, Directory images, File file) async {
  final tables = await s.db.transaction((tx) async => {
        for (final table in _tables)
          table: [
            for (final r in await tx.query(table)) Map<String, dynamic>.from(r)
          ]
      });
  final paths = <String>[];
  for (final p in tables['product']!) {
    final list = _photos(p).cast<String>();
    p['photos'] =
        jsonEncode(List.generate(list.length, (i) => paths.length + i));
    paths.addAll(list);
  }
  final stream = await file.open(mode: FileMode.write);
  try {
    await stream.writeFrom(ascii.encode(_magic));
    await _block(stream, utf8.encode(jsonEncode(tables)), _maxData);
    for (final path in paths) {
      final source = File(path);
      require(
          _owned(source, images) &&
              await source.exists() &&
              await source.length() <= _maxPhoto,
          '商品图片缺失或过大，请先检查图片');
      await _block(stream, await source.readAsBytes(), _maxPhoto);
    }
    await stream.flush();
  } finally {
    await stream.close();
  }
}

class BackupPlan {
  final Map<String, List<RowData>> tables;
  final List<File> _staged;
  bool _accepted = false;
  BackupPlan._(this.tables, this._staged);
  String get summary =>
      '${tables["space"]!.length} 个空间 · ${tables["product"]!.length} 种商品 · ${tables["lot"]!.length} 条库存与分份记录 · ${tables["movement"]!.length} 条流水 · ${_staged.length} 张图片';
  // 只读回验与恢复共用解析规则。只有准备恢复时才在图片目录创建副本。
  static Future<void> verify(Inventory s, File file) async {
    await _parse(s, null, file);
  }

  static Future<BackupPlan> inspect(Inventory s, Directory images, File file) =>
      _parse(s, images, file);
  static Future<BackupPlan> _parse(
      Inventory s, Directory? images, File file) async {
    final input = await file.open();
    final result = BackupPlan._({}, []);
    try {
      final version = ascii.decode(await input.read(_magic.length));
      final legacy = version == 'BZQ-4.1\n';
      require(
          legacy ||
              version == 'BZQ-5.1\n' ||
              version == 'BZQ-6.1\n' ||
              version == _magic,
          '不支持的备份版本');
      final raw =
          jsonDecode(utf8.decode(await _read(input, _maxData))) as RowData;
      final early = legacy || version == 'BZQ-5.1\n';
      if (early) raw['daily_stat'] = [];
      require(
          raw.keys.toSet().containsAll(_tables) && raw.length == _tables.length,
          '备份缺少必要数据表');
      for (final table in _tables) {
        final schema = await s.db.rawQuery('PRAGMA table_info($table)');
        final columns = schema.map((r) => r['name']).toSet();
        final rows = List<RowData>.from(raw[table]);
        for (final row in rows) {
          if (version != _magic && table == 'lot') row['supplier'] = '';
          if (early) {
            if (table == 'product') row.addAll(productInfo);
            if (table == 'lot') row.addAll(lotInfo);
          }
          if (legacy && table == 'lot') {
            for (final k in archiveColumns) {
              row[k] = 0;
            }
            if (row['qty'] == 0) row['archivedAt'] = row['updated'];
          }
          require(row.length == columns.length && columns.containsAll(row.keys),
              '备份字段与当前版本不符');
          for (final spec in schema) {
            final v = row[spec['name']];
            if (v == null && spec['notnull'] == 0 && spec['pk'] == 0) continue;
            require(
                spec['type'] == 'INTEGER' ? v is int : v is String, '备份字段类型异常');
          }
        }
        result.tables[table] = rows;
      }
      result._validate();
      if (images != null) await images.create(recursive: true);
      int nextPhoto = 0;
      final stamp = DateTime.now().microsecondsSinceEpoch;
      for (final p in result.tables['product']!) {
        final target = <String>[];
        for (final key in _photos(p)) {
          require(key is int && key == nextPhoto, '图片索引错误');
          nextPhoto++;
          final data = await _read(input, _maxPhoto);
          require(
              data.length >= 4 &&
                  data[0] == 255 &&
                  data[1] == 216 &&
                  data[data.length - 2] == 255 &&
                  data.last == 217,
              '图片内容损坏');
          if (images == null) continue;
          final f = File('${images.path}/product-r$stamp-$key.jpg');
          await f.create(exclusive: true);
          result._staged.add(f);
          await f.writeAsBytes(data, flush: true);
          target.add(f.path);
        }
        if (images != null) p['photos'] = jsonEncode(target);
      }
      require(await input.position() == await input.length(), '备份中存在多余内容');
      return result;
    } catch (e) {
      await result.discard();
      rethrow;
    } finally {
      await input.close();
    }
  }

  void _validate() {
    final prefs = {for (final r in tables['pref']!) r['k']: r['v']};
    require(weekStart.containsKey(prefs['weekStart'] ?? 1), '日历周起始无效');
    final spaces = tables['space']!.map((s) => s['id']).toSet();
    final rules = tables['rule']!.map(Rule.read).toList();
    for (final rule in rules) {
      rule.validate();
    }
    require(
        spaces.contains(prefs['activeSpace']) &&
            rules.any((r) => r.id == prefs['defaultRule']) &&
            rules.any((r) => r.id == 1),
        '默认配置不完整');
    final nodes = {for (final n in tables['node']!) n['id']: n};
    for (final sid in spaces) {
      final folder = nodes[prefs['defaultFolder$sid']];
      require(folder?['space'] == sid && folder?['kind'] == '文件夹', '缺少默认文件夹');
    }
    for (final n in nodes.values) {
      final seen = <int>{};
      var parent = n['parent'];
      while (parent != 0) {
        require(
            seen.add(parent) &&
                nodes[parent]?['space'] == n['space'] &&
                nodes[parent]?['kind'] == n['kind'],
            '目录层级异常');
        parent = nodes[parent]!['parent'];
      }
      tagsOf(n);
    }
    for (final p in tables['product']!) {
      checkProductInfo(p);
      final u = units(p);
      require(
          u.isNotEmpty &&
              u.values.first == 1 &&
              u.values.every((f) => f > 0) &&
              (p['pack'] == '' || u.containsKey(p['pack'])),
          '单位配置无效');
    }
    for (final l in tables['lot']!) {
      checkLotInfo(l);
      if (l['bought'] != '') validDay(l['bought']);
      for (final k in [
        'madeTime',
        'openedTime',
        'expiryTime',
        'originalTime'
      ]) {
        if (l[k] != '') validTime(l[k]);
      }
      require(
          (l['deletedAt'] == 0 ? l['deletedQty'] == 0 : l['qty'] == 0) &&
              (l['archiveQty'] == 0 || l['archivedAt'] > 0),
          '回收或归档记录异常');
      final end = effectiveEnd(l);
      require(
          l['expiry'] == end.$1 &&
              l['expiryTime'] == end.$2 &&
              (!isPortion(l) || l['qty'] <= l['portionSize']),
          '批次日期或分份数据不一致');
      for (final key in ['made', 'opened', 'original', 'expiry', 'critical']) {
        if (l[key] != '') validDay(l[key]);
      }
      tagsOf(l);
    }
    for (final d in tables['daily_stat']!) {
      validDay(d['day']);
      require(
          d['near'] >= 0 &&
              d['expired'] >= 0 &&
              d['near'] + d['expired'] <= d['active'],
          '每日统计异常');
      final totals = Map<String, String>.from(jsonDecode(d['totals']));
      require(totals.keys.every(currencies.contains), '统计币种异常');
    }
    for (final r in tables['setting']!) {
      final value = jsonDecode(r['v']);
      checkPreference(r['k'], value);
      if (r['k'] == 'currencies') validateCurrencies(List<String>.from(value));
      if (r['k'] == 'eventTypes') {
        require(
            value is List &&
                value.isNotEmpty &&
                value.every(eventNames.contains),
            '日历设置无效');
      }
      if (r['k'].startsWith('calc')) {
        require(value is List && value.length <= 5, '期限历史无效');
        for (final item in value) {
          require(
              item is RowData &&
                  item.keys.toSet().difference({
                    'made',
                    'original',
                    'life',
                    'lifeUnit',
                    'inclusive',
                    'auto'
                  }).isEmpty &&
                  item['auto'] == 1 &&
                  item['life'] > 0 &&
                  productionExpiry(validDay(item['made']), item['life'],
                          item['lifeUnit'], item['inclusive'] == 1) ==
                      item['original'],
              '计算结果无效');
        }
      }
      if (r['k'] == 'priority') {
        require(
            value is List &&
                value.length == 3 &&
                value.toSet().containsAll(priorities),
            '扣减偏好无效');
      }
      if (r['k'] == 'cards') {
        require(value is Map, '卡片设置无效');
        for (final e in cardOptions.entries) {
          require(
              value[e.key] == null || e.value.contains(value[e.key]), '显示选项无效');
        }
        for (final mode in cardModes) {
          final fields = value[mode];
          if (fields != null) {
            require(
                fields is List &&
                    fields.contains('名称') &&
                    fields.toSet().length == fields.length &&
                    fields.every(cardFields.contains),
                '卡片字段无效');
          }
        }
      }
      if (r['k'].startsWith('unit')) require(value is String, '显示单位无效');
      if (r['k'] == 'shortcuts' || r['k'].startsWith('search')) {
        require(
            value is List && value.every((v) => v is String), '快捷操作或搜索设置无效');
      }
    }
    final keys = tables['lot']!.firstOrNull?.keys.toSet();
    for (final m in tables['movement']!) {
      if (m['prior'] == null) continue;
      final snapshot = jsonDecode(m['prior']);
      require(snapshot is List, '流水快照异常');
      for (final l in snapshot) {
        require(
            l is RowData &&
                keys != null &&
                keys.containsAll(l.keys) &&
                l['pid'] == m['pid'] &&
                (l['space'] ?? 1) == m['space'],
            '快照所属商品或字段异常');
      }
    }
  }

  Future<void> discard() async {
    if (_accepted) return;
    for (final f in _staged) {
      if (await f.exists()) await f.delete();
    }
  }

  Future<void> restore(Inventory s, Directory images) async {
    require(!_accepted, '本次恢复已完成');
    final old = [
      for (final p in s.catalog)
        for (final path in _photos(p)) File(path)
    ];
    for (final f in _staged) {
      require(await f.exists(), '暂存图片已失效');
    }
    await s.db.transaction((tx) async {
      for (final name in _tables.reversed) {
        await tx.delete(name);
      }
      for (final name in _tables) {
        final batch = tx.batch();
        for (final row in tables[name]!) {
          batch.insert(name, row);
        }
        await batch.commit(noResult: true);
        final count = Sqflite.firstIntValue(
            await tx.rawQuery('SELECT count(*) FROM $name'));
        require(count == tables[name]!.length, '恢复条数不一致');
      }
      require(
          (await tx.rawQuery('PRAGMA foreign_key_check')).isEmpty, '恢复后关联异常');
    });
    _accepted = true;
    await s.load();
    for (final f in old) {
      if (_owned(f, images)) {
        try {
          if (await f.exists()) await f.delete();
        } on FileSystemException {/* 已提交数据不因旧图清理失败而回退。 */}
      }
    }
  }
}
