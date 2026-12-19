part of 'main.dart';

const widgetChannel = MethodChannel('expiry/widget');

RowData? widgetCriteria(Inventory s, int node) {
  if (node == 0) return {};
  final item = s.node(node);
  if (item == null || item['space'] != s.space) return null;
  final key = orgKeys[item['kind']];
  return key == null
      ? null
      : {
          key: [node]
        };
}

// 两端都只接受当前空间中仍有效的范围与批次，过期链接不降级为全空间。
({String state, RowData scope, RowData? lot})? widgetRoute(
    Inventory s, RowData target) {
  final state = target['state'], node = target['node'], id = target['lot'];
  if (target['space'] != s.space ||
      node is! int ||
      id is! int ||
      id < 0 ||
      state is! String ||
      !['在用', '临期', '已过期', '已归档'].contains(state)) {
    return null;
  }
  final scope = widgetCriteria(s, node);
  if (scope == null) return null;
  RowData? lot;
  if (id != 0) {
    lot = s.lots.where((l) => l['id'] == id).firstOrNull;
    if (lot == null ||
        state != '在用' ||
        lot['qty'] == 0 ||
        !s.accepts(lot, s.product(lot['pid']), scope)) {
      return null;
    }
  }
  return (state: state, scope: scope, lot: lot);
}

RowData widgetSnapshot(Inventory s, {int node = 0}) {
  final scope = widgetCriteria(s, node);
  final products = {for (final p in s.products) p['id']: p};
  final rows = s.lots.toList()..sort(byDate);
  RowData render(RowData lot) {
    final p = products[lot['pid']]!;
    final selected = scope != null && (node == 0 || s.accepts(lot, p, scope));
    return {
      'id': lot['id'],
      'batch': batchId(lot),
      'name': selected && lot['qty'] > 0 ? p['name'] : '',
      'included': selected,
      'archived': lot['qty'] == 0,
      'expiry': lot['expiry'] ?? '',
      'time': lot['expiryTime'] ?? '',
      'critical': lot['critical'] ?? ''
    };
  }

  return {
    'space': s.space,
    'language': s.option('语言'),
    'node': node,
    'scopeTitle': scope == null ? '' : s.path(node),
    'valid': scope != null,
    'rows': rows.map(render).toList()
  };
}

Future<int> readWidgetRange(int space) async =>
    (await widgetChannel.invokeMethod<int>('scope', {'space': space})) ?? 0;

// 让前台刷新与手动设置有确定顺序，旧快照不会覆盖刚保存的范围。
final _publishing = Expando<Future<void>>();
Future<void> publishIosWidgets(Inventory s, {int? node}) {
  final space = s.space;
  final work = (_publishing[s] ?? Future<void>.value()).then((_) async {
    final choice = node ?? await readWidgetRange(space);
    if (s.space != space) {
      if (node != null) throw const FormatException('选择范围不在当前空间');
      return;
    }
    final snapshot = widgetSnapshot(s, node: choice);
    if (node != null && snapshot['valid'] != true) {
      throw const FormatException('选择范围不在当前空间');
    }
    if (node == null) {
      await widgetChannel.invokeMethod('refresh', snapshot);
    } else {
      await widgetChannel.invokeMethod('setScope', snapshot);
    }
  });
  _publishing[s] = work.catchError((Object _) {});
  return work;
}

class WidgetRangePage extends StatefulWidget {
  const WidgetRangePage({super.key});
  @override
  State<WidgetRangePage> createState() => _WidgetRangeState();
}

class _WidgetRangeState extends State<WidgetRangePage> {
  late final int space = stock.space;
  int? selected;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    updateRange();
  }

  Future<void> updateRange([int? node]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (stock.space != space) throw const FormatException('选择范围不在当前空间');
      if (node != null) await publishIosWidgets(stock, node: node);
      final value = node ?? await readWidgetRange(space);
      if (mounted) setState(() => selected = value);
    } catch (_) {
      if (mounted) message(context, '组件更新失败');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget option(int id, String label) => RadioListTile<int>(
      value: id,
      groupValue: selected,
      title: Text(label),
      onChanged: busy ? null : (v) => updateRange(v));
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const UiText('今日库存显示范围')),
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        const UiText('长按主屏幕添加今日库存和库存概览', style: bold),
        const SizedBox(height: 8),
        const UiText('同一空间的今日库存组件共用选择。库存概览始终显示整个空间。', style: small),
        if (busy) const LinearProgressIndicator(),
        if (selected == null && !busy)
          TextButton(onPressed: updateRange, child: const UiText('重新读取任务状态')),
        if (selected != null && widgetCriteria(stock, selected!) == null)
          const UiText('组件范围已失效，请重新配置', style: TextStyle(color: Colors.red)),
        option(0, '${ui('当前空间')} · ${stock.spaceName}'),
        for (final kind in orgKeys.keys)
          if (stock.tree(kind).isNotEmpty) ...[
            heading(kind),
            for (final n in stock.tree(kind))
              option(n['id'], stock.path(n['id']))
          ]
      ])));
}
