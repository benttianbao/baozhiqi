import 'package:sqflite/sqflite.dart';
import 'dart:convert';
import 'calendar_data.dart';
import 'costs.dart';
import 'database.dart';
import 'domain.dart';
import 'inventory.dart';

const legacyFields = [
  '名称',
  '分类',
  '条码',
  '生产日期',
  '保质期数值',
  '保质期单位',
  '到期日期',
  '数量',
  '单位',
  '备注',
  '状态'
];
const csvGroups = {
  '商品资料': ['名称', '分类', '品牌', '规格', '条码', '评分', '详情', '容量', '标价', '标价币种'],
  '归属与批次': ['文件夹', '位置', '标签', '批号', '来源', '供应商', '存放说明'],
  '日期与期限': [
    '生产日期',
    '生产时间',
    '保质期数值',
    '保质期单位',
    '含生产日',
    '自动推算',
    '原到期日',
    '原到期时间',
    '开封日期',
    '开封时间',
    '开封保质期',
    '开封单位',
    '到期日期',
    '到期时间',
    '临期日',
    '购买日期'
  ],
  '库存与费用': [
    '数量',
    '单位',
    '剩余数量',
    '单价',
    '总价',
    '购入数量',
    '币种',
    '使用次数',
    '状态',
    '备注',
    '图片路径'
  ]
};
final csvFields = csvGroups.values.expand((v) => v).toList();
const referenceFields = ['临期日', '状态', '图片路径'];
const _aliases = {
  '商品名称': '名称',
  '品名': '名称',
  'name': '名称',
  '到期日': '到期日期',
  '生产日': '生产日期',
  '购买来源': '来源',
  'quantity': '数量',
  'unit': '单位',
  'barcode': '条码',
  'category': '分类',
  '出厂日期': '生产日期'
};
const _product = {
  '名称': 'name',
  '分类': 'category',
  '品牌': 'brand',
  '规格': 'spec',
  '条码': 'barcode',
  '详情': 'description',
  '容量': 'capacity',
  '标价': 'listPrice',
  '标价币种': 'listCurrency'
};
const _lot = {
  '批号': 'code',
  '来源': 'source',
  '供应商': 'supplier',
  '存放说明': 'place',
  '生产时间': 'madeTime',
  '保质期单位': 'lifeUnit',
  '开封时间': 'openedTime',
  '开封单位': 'periodUnit',
  '单价': 'price',
  '总价': 'paid',
  '币种': 'currency',
  '备注': 'note'
};

String _path(Inventory s, int? id) => s.path(id).replaceAll(' / ', '/');
List<RowData> csvScope(Inventory s, String scope, List<RowData> current,
    {Object? target}) {
  final ids = current.map((l) => l['id']).toSet();
  return s.lots
      .where((l) => switch (scope) {
            '全部' => true,
            '当前筛选' => ids.contains(l['id']),
            '文件夹' => s.ancestors(l['folder']).contains(target),
            '位置' => s.ancestors(l['location']).contains(target),
            '标签' => tagsOf(l).any((id) => s.ancestors(id).contains(target)),
            '来源' => l['source'] == target,
            _ => false
          })
      .toList();
}

String stockCsv(Inventory s, List<RowData> rows, [Set<String>? fields]) {
  final header = fields == null ||
          fields.length == legacyFields.length &&
              fields.containsAll(legacyFields)
      ? legacyFields
      : csvFields.where(fields.contains).toList();
  require(header.contains('名称'), '必须导出名称');
  require(rows.isNotEmpty, '没有可导出的数据');
  final products = {for (final p in s.products) p['id']: p};
  List<String> values(RowData l) {
    final p = products[l['pid']]!;
    final row = <String, dynamic>{
      for (final e in _product.entries) e.key: p[e.value],
      for (final e in _lot.entries) e.key: l[e.value],
      '评分': p['rating'],
      '文件夹': _path(s, l['folder']),
      '位置': _path(s, l['location']),
      '标签': tagsOf(l).map((id) => _path(s, id)).join('；'),
      '生产日期': l['made'],
      '保质期数值': l['life'],
      '含生产日': l['inclusive'],
      '自动推算': l['auto'],
      '原到期日': l['original'],
      '原到期时间': l['originalTime'],
      '开封日期': l['opened'],
      '开封保质期': l['period'],
      '到期日期': l['expiry'],
      '到期时间': l['expiryTime'],
      '临期日': l['critical'],
      '购买日期': l['bought'],
      '数量': decimal(l['qty']),
      '剩余数量': decimal(l['qty']),
      '单位': units(p).entries.firstWhere((e) => e.value == 1).key,
      '购入数量': decimal(l['purchaseQty']),
      '使用次数': l['uses'],
      '状态': stateOf(l, s.now, time: s.minute),
      '图片路径': (jsonDecode(p['photos']) as List).join('；')
    };
    return [for (final k in header) (row[k] ?? '').toString()];
  }

  return csvText([header, ...rows.map(values)]);
}

String csvDate(String value) {
  if (value.isEmpty) {
    return '';
  }
  final m = RegExp(r'^(\d{4})([-/年])(\d{1,2})([-/月])(\d{1,2})(日?)$')
      .firstMatch(value);
  require(
      m != null &&
          (m[2] == '年'
              ? m[4] == '月' && m[6] == '日'
              : m[2] == m[4] && m[6] == ''),
      '日期格式无效');
  return validDay('${m![1]}-${m[3]!.padLeft(2, "0")}-${m[5]!.padLeft(2, "0")}');
}

// 引号内的换行属于同一条记录。引号未闭合时无法安全判断下一条的起点。
List<List<String>> csvRecords(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  bool quoted = false, closed = false;
  int count = 0;
  void endCell() {
    require(row.length < 128 && ++count <= 500000, 'CSV 列数或单元格过多，请分批导入');
    row.add(cell.toString());
    cell.clear();
    closed = false;
  }

  void endRow() {
    endCell();
    if (row.any((v) => v.trim().isNotEmpty) || row.length > 1) {
      rows.add(row);
    }
    require(rows.length <= 10001, '请每次最多导入一万行');
    row = <String>[];
  }

  for (int i = text.startsWith('\ufeff') ? 1 : 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
        closed = true;
      }
    } else if (c == ',') {
      endCell();
    } else if (c == '\n' || c == '\r') {
      endRow();
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') {
        i++;
      }
    } else if (c == '"' && cell.isEmpty && !closed) {
      quoted = true;
    } else {
      require(!closed || c.trim().isEmpty, '第 ${rows.length + 1} 条记录的引号后有多余字符');
      if (!closed) {
        cell.write(c);
      }
    }
  }
  require(!quoted, '第 ${rows.length + 1} 条记录引号未闭合，请修正后重试');
  if (row.isNotEmpty || cell.isNotEmpty || closed) {
    endRow();
  }
  require(rows.isNotEmpty, '文件为空或格式不对');
  return rows;
}

String _field(String name) {
  final key = name.trim().toLowerCase();
  return _aliases[key] ?? (csvFields.contains(key) ? key : '');
}

class CsvSheet {
  final List<List<String>> rows;
  late bool hasHeader;
  late List<String> mapping;
  CsvSheet(String text) : rows = csvRecords(text) {
    final first = rows.first;
    hasHeader = first.length != legacyFields.length ||
        first.any((name) => _field(name) == '名称') ||
        first.where((v) => _field(v) != '').length >= 3;
    reset(hasHeader);
  }
  List<String> get header => hasHeader
      ? rows.first
      : rows.first.length == 11
          ? legacyFields
          : List.generate(rows.first.length, (i) => '第 ${i + 1} 列');
  void reset(bool useHeader) {
    hasHeader = useHeader;
    mapping = header.map(_field).toList();
  }

  bool get automatic =>
      (hasHeader ? header.first.trim() == '名称' : header.length == 11) &&
      mapping.every((k) => k != '') &&
      mapping.toSet().length == mapping.length;
  List<CsvLine> preview(Inventory s, {int? folder}) {
    require(mapping.contains('名称'), '请映射名称列');
    final keys = mapping.where((e) => e != '').toList();
    require(keys.length == keys.toSet().length, '同一字段不能重复映射');
    require(rows.length > (hasHeader ? 1 : 0), '文件为空或格式不对');
    require(rows.length - (hasHeader ? 1 : 0) <= 10000, '请每次最多导入一万行');
    final paths = {
      for (final kind in depths.keys)
        kind: {for (final n in s.tree(kind)) _path(s, n['id']): n['id'] as int}
    };
    final existing = s.lots.map((l) => l['pid']).toSet();
    final names = s.products
        .where((p) => existing.contains(p['id']))
        .map((p) => p['name'])
        .toSet();
    final lines = <CsvLine>[];
    for (int i = hasHeader ? 1 : 0; i < rows.length; i++) {
      final row = rows[i];
      final line = CsvLine(i + 1);
      lines.add(line);
      try {
        require(row.length == mapping.length, '列数与表头不一致');
        final data = {
          for (int j = 0; j < row.length; j++)
            if (mapping[j] != '') mapping[j]: row[j]
        };
        line.parse(data, s, paths, folder);
        line.same = names.contains(line.p['name']);
      } on FormatException catch (e) {
        line.error = e.message;
      }
    }
    return lines;
  }
}

class CsvLine {
  final int number;
  final RowData p = {...productDefaults(), ...productInfo},
      l = {...lotDefaults(), ...lotInfo};
  bool same = false;
  String? error;
  CsvLine(this.number);
  void parse(Map<String, String> data, Inventory s,
      Map<String, Map<String, int>> paths, int? folder) {
    String val(String k, [String fallback = '']) {
      final text = data[k] ?? '';
      if (text.trim().isEmpty) {
        return fallback;
      }
      final raw =
          RegExp(r"^'\s*[=+@-]").hasMatch(text) ? text.substring(1) : text;
      return k == '备注' || k == '详情' ? raw : raw.trim();
    }

    int integer(String key, [int fallback = 0]) {
      final n = val(key);
      if (n.isEmpty) {
        return fallback;
      }
      require(RegExp(r'^\d{1,9}$').hasMatch(n), '$key 须为非负整数');
      return int.parse(n);
    }

    int node(String k, String path, int fallback) {
      if (path.isEmpty) {
        return fallback;
      }
      final id = paths[k]![path.replaceAll(' / ', '/')];
      require(id != null, '找不到$k「$path」，请先创建或调整映射');
      return id!;
    }

    for (final e in _product.entries) {
      p[e.value] = val(e.key, p[e.value]);
    }
    for (final e in _lot.entries) {
      l[e.value] = val(e.key, l[e.value] ?? '');
    }
    require(p['name'] != '', '名称为空');
    p['rating'] = integer('评分');
    p['units'] = jsonEncode({val('单位', '件'): 1});
    checkProductInfo(p);
    final qty = quantity(val('剩余数量', val('数量', '1')));
    final sourceDate = csvDate(val('生产日期'));
    final manual =
        csvDate(data.containsKey('原到期日') ? val('原到期日') : val('到期日期'));
    final manualTime = data.containsKey('原到期时间') ? val('原到期时间') : val('到期时间');
    final n = integer('保质期数值');
    final mode = integer('自动推算', manual == '' && n > 0 ? 1 : 0);
    require(mode <= 1, '自动推算只能填 0 或 1');
    final auto = manual != '' && (sourceDate == '' || n == 0) ? 0 : mode;
    final inclusive = integer('含生产日', s.inclusive ? 1 : 0);
    require(auto <= 1 && inclusive <= 1, '自动推算与含生产日只能填 0 或 1');
    final period = integer('开封保质期');
    if (period > 0) {
      p['pack'] = units(p).keys.first;
    }
    for (final k in ['lifeUnit', 'periodUnit']) {
      require(['小时', '天', '周', '月', '年'].contains(l[k]), '期限单位须为小时、天、周、月或年');
    }
    require(n <= 365000 && period <= 365000, '期限过大');
    require(l['periodUnit'] != '小时' || period > 0, '开封小时数须大于零');
    require(auto != 1 || l['lifeUnit'] != '小时' || n > 0, '小时保质期须大于零');
    final end = auto == 1 && n > 0
        ? deadline(sourceDate, l['madeTime'], n, l['lifeUnit'],
            inclusive: inclusive == 1)
        : (manual, manualTime);
    if (auto == 1 && n > 0 && manual != '') {
      require(manual == end.$1 && (manualTime == '' || manualTime == end.$2),
          '推算期限与原到期日不符');
    }
    require(
        end.$1 == '' ||
            sourceDate == '' ||
            cutoff(end.$1, end.$2).compareTo('$sourceDate ${l["madeTime"]}') >=
                0,
        '到期时间早于生产时间');
    final tags = val('标签')
        .split('；')
        .where((v) => v.trim() != '')
        .map((v) => node('标签', v.trim(), 0))
        .toSet()
        .toList();
    l.addAll({
      'space': s.space,
      'folder': folder ?? node('文件夹', val('文件夹'), s.defaultFolder),
      'location': node('位置', val('位置'), 0),
      'tags': jsonEncode(tags),
      'qty': qty,
      'uses': integer('使用次数'),
      'purchaseQty':
          quantity(val('购入数量', l['paid'] == '' ? '0' : decimal(qty))),
      'made': sourceDate,
      'life': n,
      'auto': auto,
      'inclusive': inclusive,
      'original': end.$1,
      'originalTime': end.$2,
      // 开封记录自带操作时刻，不改变原批次的日期精度。小时开封期单独读取开封时刻。
      'precise': end.$2 != '' || l['madeTime'] != '' ? 1 : 0,
      'bought': csvDate(val('购买日期')),
      'opened': csvDate(val('开封日期')),
      'period': period
    });
    for (final key in ['original', 'made', 'opened']) {
      final time = l['${key}Time'];
      if (time != '') {
        validTime(time);
        require(l[key] != '', '时刻缺少对应日期');
      }
    }
    if (auto == 0 && l['precise'] == 1 && manual != '') {
      validTime(manualTime);
    }
    checkLotInfo(l);
    final effective = effectiveEnd(l);
    l['expiry'] = effective.$1;
    l['expiryTime'] = effective.$2;
  }
}

class ImportReport {
  int saved = 0, skipped = 0;
  final errors = <int, String>{};
  String get summary => '成功 $saved 条 / 跳过 $skipped 条 / 失败 ${errors.length} 条';
}

// 各行独立提交。失败行的商品、批次和流水一起回滚，不会覆盖已有商品。
Future<ImportReport> importCsv(Inventory s, List<CsvLine> lines,
    {bool skipSame = false}) async {
  require(lines.isNotEmpty, '文件为空或格式不对');
  final report = ImportReport();
  for (final line in lines) {
    if (line.error != null) {
      report.errors[line.number] = line.error!;
      continue;
    }
    if (skipSame && line.same) {
      report.skipped++;
      continue;
    }
    final l = Map<String, dynamic>.from(line.l);
    try {
      require(l['space'] == s.space, '空间已变化，请重新导入');
      await s.db.transaction((tx) async {
        final pid = await tx.insert('product', line.p);
        l['pid'] = pid;
        await s.storeLot(tx, l);
        await s.log(tx, pid, [], '导入',
            'CSV · ${decimal(l["qty"])} ${units(line.p).keys.first}',
            ids: [l['id']]);
      });
      report.saved++;
    } on FormatException catch (e) {
      report.errors[line.number] = e.message;
    } on DatabaseException {
      report.errors[line.number] = '数据库写入失败，已回滚本行';
    }
  }
  if (report.saved > 0) {
    await s.load();
  }
  return report;
}
