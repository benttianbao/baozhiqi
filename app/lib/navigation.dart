part of 'main.dart';

const navIcons = {
  '首页': Icons.home_outlined,
  '日历': Icons.calendar_month_outlined,
  '统计': Icons.bar_chart,
  '我的': Icons.person_outline
};
const actionIcons = {
  '手动添加': Icons.edit_outlined,
  '扫码入库': Icons.qr_code_scanner,
  '历史商品': Icons.history,
  '批量入库': Icons.playlist_add,
  '批量出库': Icons.playlist_remove,
  '库存调整': Icons.tune,
  '连续扫码': Icons.document_scanner_outlined,
  '库存盘点': Icons.fact_check_outlined,
  '库存总览': Icons.inventory_2_outlined,
  '期限计算器': Icons.calculate_outlined,
  '活动历史': Icons.receipt_long_outlined,
  '归档与回收站': Icons.restore_from_trash_outlined
};
const sideIcons = {
  '某天到期': Icons.event_outlined,
  '品牌': Icons.sell_outlined,
  '来源': Icons.storefront_outlined,
  '供应商': Icons.local_shipping_outlined,
  '安全库存': Icons.shield_outlined,
  '已开封': Icons.lock_open_rounded,
  '无到期日': Icons.all_inclusive,
  '置顶': Icons.push_pin_outlined
};

extension _HomeNavigation on _HomeState {
  void switchTab(int index) {
    FocusScope.of(context).unfocus();
    changeTab(index);
  }

  Widget navigation() {
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 8,
        child: SafeArea(
            top: false,
            child: Row(children: [
              for (final name in stock.layout('底部导航'))
                Expanded(
                    child: name == '＋'
                        ? Tooltip(
                            message: ui('添加记录'),
                            triggerMode: TooltipTriggerMode.manual,
                            child: InkWell(
                                onTap: () => createFrom('单击＋'),
                                onLongPress: () => createFrom('长按＋'),
                                child: Center(
                                    heightFactor: 1,
                                    child: Container(
                                        width: 48,
                                        height: 48,
                                        decoration: BoxDecoration(
                                            color: accent,
                                            shape: BoxShape.circle),
                                        child: Icon(Icons.add,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onPrimary,
                                            size: 30)))))
                        : InkWell(
                            onTap: () => switchTab(
                                ['首页', '我的', '日历', '统计'].indexOf(name)),
                            child: Builder(builder: (c) {
                              final on = ['首页', '我的', '日历', '统计'][page] == name;
                              final color = on
                                  ? accent
                                  : Theme.of(c).colorScheme.onSurfaceVariant;
                              return Semantics(
                                  selected: on,
                                  child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 3, vertical: 7),
                                      child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                                on && name == '首页'
                                                    ? Icons.home
                                                    : navIcons[name],
                                                color: color),
                                            FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: UiText(name,
                                                    style: TextStyle(
                                                        color: color,
                                                        fontSize: 13,
                                                        fontWeight: on
                                                            ? FontWeight.bold
                                                            : FontWeight
                                                                .normal)))
                                          ])));
                            })))
            ])));
  }

  Future<void> createFrom(String gesture) async {
    String? action = stock.option(gesture);
    if (action == '快捷菜单') {
      final choices = stock.layout('快捷菜单');
      action = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          builder: (c) => SafeArea(
              child: SingleChildScrollView(
                  child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
                      child: LayoutBuilder(
                          builder: (c, box) => Wrap(runSpacing: 8, children: [
                                for (final name in choices)
                                  SizedBox(
                                      width: box.maxWidth / 3,
                                      child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(16),
                                          onTap: () => Navigator.pop(c, name),
                                          child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      vertical: 9,
                                                      horizontal: 4),
                                              child: Column(children: [
                                                CircleAvatar(
                                                    radius: 24,
                                                    backgroundColor: Theme.of(c)
                                                        .colorScheme
                                                        .primaryContainer,
                                                    child: Icon(
                                                        actionIcons[name],
                                                        color: Theme.of(c)
                                                            .colorScheme
                                                            .onPrimaryContainer)),
                                                const SizedBox(height: 7),
                                                FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    child: UiText(name))
                                              ]))))
                              ]))))));
    }
    if (!mounted || action == null) return;
    if (moreActions.contains(action)) {
      open(action);
      return;
    }
    if (action == '批量入库' || action == '批量出库' || action == '库存调整') {
      await go(context, QuickStock(action));
      return;
    }
    RowData? product;
    if (action == '历史商品') {
      if (stock.products.isEmpty) {
        message(context, '还没有可复用的商品');
        return;
      }
      product = await choose<RowData>(context, '历史商品', {
        for (final p in stock.products)
          p: joinInfo([p['name'], info(p), p['barcode']])
      });
      if (product == null || !mounted) return;
    }
    await go(
        context,
        EditPage(
            product: product,
            scanFirst: action == '扫码入库',
            scope: page == 0 ? criteria : {},
            onFolder: (id) {
              if (mounted) {
                switchTab(0);
                apply({
                  'folder': [id]
                });
              }
            }));
  }

  Future<void> browseSide(String key) async {
    Navigator.pop(context);
    if (key == '某天到期') {
      final d = await showDatePicker(
          context: context,
          firstDate: DateTime(1000),
          lastDate: DateTime(9999, 12, 31),
          initialDate: DateTime.now());
      if (mounted && d != null) {
        apply({'expiryFrom': day(d), 'expiryTo': day(d)});
      }
      return;
    }
    if (['品牌', '来源', '供应商'].contains(key)) {
      final values = <String>{
        for (final l in stock.lots)
          if (l['qty'] > 0)
            (key == '品牌'
                ? stock.product(l['pid'])['brand']
                : l[key == '来源' ? 'source' : 'supplier']) as String
      }..remove('');
      if (values.isEmpty) {
        message(context, '还没有记录$key');
        return;
      }
      final v = await choose<String>(
          context, key, {for (final s in values.toList()..sort()) s: s});
      if (v != null && mounted) {
        apply({
          {'品牌': 'brand', '来源': 'channel', '供应商': 'supplier'}[key]!: v
        });
      }
      return;
    }
    apply(switch (key) {
      '安全库存' => {'safe': true},
      '已开封' => {'opened': true},
      '无到期日' => {
          'state': ['无到期日']
        },
      _ => {'pin': true}
    });
  }
}

class QuickStock extends StatefulWidget {
  final String action;
  const QuickStock(this.action, {super.key});
  @override
  State<QuickStock> createState() => _QuickStockState();
}

class _QuickStockState extends State<QuickStock> {
  final selected = <int>{};
  String query = '';
  bool busy = false;
  @override
  Widget build(BuildContext c) {
    final adjust = widget.action == '库存调整', add = widget.action == '批量入库';
    final rows = stock.lots
        .where((l) =>
            (add || adjust || l['qty'] > 0) &&
            stock.accepts(l, stock.product(l['pid']), {'word': query}))
        .toList();
    return Scaffold(
        appBar: AppBar(title: UiText(widget.action)),
        body: Column(children: [
          Padding(
              padding: const EdgeInsets.all(14),
              child: field('搜索商品或批号', query, (v) => setState(() => query = v))),
          if (add) const UiText('选择已有批次进行补货，也可以连续扫码新增。', style: small),
          if (add)
            TextButton.icon(
                onPressed: () async {
                  await go(context, const ScanPage());
                  if (mounted) setState(() {});
                },
                icon: const Icon(Icons.qr_code),
                label: const UiText('连续扫码')),
          if (rows.isEmpty) const UiText('没有可选批次', style: small),
          Expanded(
              child: ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (c, i) {
                    final l = rows[i], p = stock.product(l['pid']);
                    final name = Text(p['name']), note = UiText(lotLabel(l));
                    return adjust
                        ? ListTile(
                            title: name,
                            subtitle: note,
                            onTap: () async {
                              final ok = await go<bool>(
                                  context, MovementPage(p, '调整', [l]));
                              if (mounted && ok == true) Navigator.pop(context);
                            })
                        : CheckboxListTile(
                            title: name,
                            subtitle: note,
                            value: selected.contains(l['id']),
                            onChanged: (on) => setState(() {
                                  if (on == true) {
                                    selected.add(l['id']);
                                  } else {
                                    selected.remove(l['id']);
                                  }
                                }));
                  }))
        ]),
        bottomNavigationBar: adjust
            ? null
            : SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton(
                        onPressed: selected.isEmpty || busy
                            ? null
                            : () async {
                                setState(() => busy = true);
                                try {
                                  final list = stock.lots
                                      .where((l) => selected.contains(l['id']))
                                      .toList();
                                  if (list.length != selected.length) {
                                    message(context, '记录已变更，请返回后重新选择');
                                    return;
                                  }
                                  if (await bulkDialog(context, list,
                                          operation: add ? '补货' : '出库') &&
                                      mounted) Navigator.pop(context);
                                } finally {
                                  if (mounted) setState(() => busy = false);
                                }
                              },
                        child: UiText('已选 ${selected.length} 条 · 填写数量')))));
  }
}
