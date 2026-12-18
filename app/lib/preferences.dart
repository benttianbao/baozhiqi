part of 'inventory.dart';

const navItems = ['首页', '日历', '＋', '统计', '我的'];
const entryActions = ['手动添加', '扫码入库', '历史商品', '批量入库', '批量出库', '库存调整'];
const moreActions = ['连续扫码', '库存盘点', '库存总览', '期限计算器', '活动历史', '归档与回收站'];
const gestures = ['快捷菜单', ...entryActions];
const sideItems = ['某天到期', '品牌', '来源', '供应商', '安全库存', '已开封', '无到期日', '置顶'];
const dateItems = ['今天', '昨天', '本月', '上月'];
const coreFields = ['名称', '图片', '保质期', '生产日期', '到期提醒', '数量', '单位'];
const extraFields = [
  '条码',
  '品牌',
  '规格',
  '商品扩展资料',
  '开封后保质期',
  '包装换算',
  '文件夹',
  '批号',
  '存放位置',
  '购入费用',
  '购买日期',
  '购买来源',
  '供应商',
  '备注'
];
const allFields = [...coreFields, ...extraFields];
const layoutDefaults = {
  '底部导航': navItems,
  '快捷菜单': entryActions,
  '侧栏清单': sideItems,
  '日期快捷选项': dateItems
};
const optionLists = {
  '单击＋': gestures,
  '长按＋': gestures,
  '默认生产日': ['留空', '今天', '昨天'],
  '默认期限单位': ['天', '周', '月', '年'],
  '期限模式': ['自动推算', '直接指定', '沿用上次'],
  '保存后': ['返回原页面', '再加一次', '所在文件夹'],
  '扫码名称': ['原名', '品牌和名称', '品牌、名称和规格', '每次询问'],
  '主题色': ['绿色', '青色', '蓝色', '紫色', '橙色', '玫红'],
  '显示模式': ['跟随系统', '浅色', '深色'],
  '字号': ['跟随系统', '标准', '大', '特大'],
  '语言': ['简体中文', '繁體中文', 'English'],
};
const switches = ['关联文件夹', '关联位置', '关联标签', '扫码提示音'];
const commonUnits = [
  '件',
  '个',
  '盒',
  '瓶',
  '袋',
  '包',
  '支',
  '片',
  '杯',
  '罐',
  '枚',
  'g',
  'kg',
  'ml',
  'L'
];
void checkLayout(String key, List<String> selected) {
  final allowed =
      key == '快捷菜单' ? [...entryActions, ...moreActions] : layoutDefaults[key];
  require(
      allowed != null &&
          selected.every(allowed.contains) &&
          selected.toSet().length == selected.length,
      '入口名称无效或重复');
  if (key == '底部导航') require(selected.length == navItems.length, '底部必须包含五个入口');
  if (key == '快捷菜单') require(selected.isNotEmpty, '至少保留一个快捷入口');
}

void checkPreference(String k, dynamic value) {
  if (layoutDefaults.containsKey(k)) checkLayout(k, List<String>.from(value));
  if (optionLists.containsKey(k)) {
    require(optionLists[k]!.contains(value), '未知选项');
  }
  if (switches.contains(k)) require(value is bool, '开关值无效');
  if (k == 'entryAuto') require([0, 1].contains(value), '期限模式错误');
  if (k == '常用单位') {
    final names = List<String>.from(value);
    require(
        names.isNotEmpty &&
            names.length <= 60 &&
            names.toSet().length == names.length &&
            names.every((n) => n.isNotEmpty && n.length <= 20 && n == n.trim()),
        '请保留 1 至 60 个不重复的常用单位，每个不超过 20 个字');
  }
  if (k == 'templates') {
    for (final e in Map<String, dynamic>.from(value).entries) {
      final fields = List<String>.from(e.value);
      require(
          e.key == e.key.trim() &&
              fields.toSet().length == fields.length &&
              fields.every(allFields.contains) &&
              fields.contains('名称') &&
              fields.contains('数量') &&
              fields.contains('单位') &&
              fields.contains('保质期') &&
              fields.contains('生产日期'),
          '录入模板缺少关键字段或字段重复');
    }
  }
}

String inputShortcut(String label, String now) {
  validDay(now);
  return switch (label) {
    '今天' => now,
    '昨天' => shift(now, -1),
    '本月' => now.substring(0, 8),
    '上月' => shift(now, -1, '月').substring(0, 8),
    _ => throw const FormatException('日期选项无效')
  };
}

String formatDateDigits(String raw) {
  final digits = raw.replaceAll(RegExp('[^0-9]'), '');
  require(digits.length <= 8, '日期最多 8 位');
  return [
    digits.substring(0, digits.length.clamp(0, 4)),
    if (digits.length > 4) digits.substring(4, digits.length.clamp(4, 6)),
    if (digits.length > 6) digits.substring(6)
  ].join('-');
}

String scanName(RowData p, String mode) {
  require(optionLists['扫码名称']!.take(3).contains(mode), '请选择扫码名称格式');
  String result = (p['name'] as String).trim();
  if (mode == '原名') return result;
  final brand = (p['brand'] as String).trim(),
      spec = (p['spec'] as String).trim();
  if (brand.isNotEmpty &&
      !result.toLowerCase().startsWith(brand.toLowerCase())) {
    result = '$brand $result';
  }
  if (mode == '品牌、名称和规格' &&
      spec.isNotEmpty &&
      !result.toLowerCase().contains(spec.toLowerCase())) {
    result = '$result $spec';
  }
  return result.trim();
}

extension Preferences on Inventory {
  dynamic prefValue(String key, dynamic fallback) =>
      settings[key] == null ? fallback : jsonDecode(settings[key]!);
  String option(String k) =>
      prefValue(k, k == '长按＋' ? '手动添加' : optionLists[k]!.first);
  bool enabled(String k) => prefValue(k, k != '扫码提示音');
  List<String> layout(String k) =>
      List<String>.from(prefValue(k, layoutDefaults[k]));
  List<String> get favoriteUnits =>
      List<String>.from(prefValue('常用单位', commonUnits));
  Map<String, List<String>> get templatesByCategory =>
      (prefValue('templates', <String, dynamic>{}) as RowData)
          .map((k, v) => MapEntry(k, List<String>.from(v)));
  List<String> entryFields(String category) {
    final all = templatesByCategory;
    return List<String>.of(all[category.trim()] ?? all[''] ?? coreFields);
  }

  Future<void> saveTemplate(String name, List<String>? fields) async {
    final data = templatesByCategory;
    if (fields == null) {
      data.remove(name.trim());
    } else {
      data[name.trim()] = fields;
    }
    await saveSetting('templates', data);
  }

  Future<void> resetGestures() => write((tx) async {
        await tx
            .delete('setting', where: 'k=? OR k=?', whereArgs: ['单击＋', '长按＋']);
      });
  Future<void> rebuildSearch() async {
    await db.transaction((tx) async {
      for (final name in [
        'byBarcode',
        'bySupplier',
        'perProduct',
        'dates',
        'retention',
        'timeline',
        'scopedHistory'
      ]) {
        await tx.execute('REINDEX $name');
      }
      require(
          (await tx.rawQuery('PRAGMA integrity_check')).single.values.first ==
              'ok',
          '索引校验失败');
    });
    await load();
  }
}
