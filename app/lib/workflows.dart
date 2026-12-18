part of 'main.dart';

String lotLabel(RowData l) => joinInfo([
      lotTitle(l),
      l['expiry'],
      stock.organization(l),
      amount(l['qty'], units(stock.product(l['pid'])))
    ]);
Future<RowData?> chooseLot(BuildContext c, List<RowData> rows) async {
  require(rows.isNotEmpty, '当前空间没有可操作批次');
  if (rows.length == 1) return rows.single;
  return choose<RowData>(
      c, '选择批次', {for (final l in rows) l: '#${l["id"]} · ${lotLabel(l)}'});
}

Future<RowData?> identify(BuildContext c, String code) async {
  final list = stock.products.where((p) => p['barcode'] == code).toList();
  if (list.isEmpty) return null;
  if (list.length == 1) return list.single;
  return choose<RowData>(c, '同码商品 · $code', {
    for (final p in list) p: joinInfo([p['name'], info(p), '档案 #${p["id"]}'])
  });
}

Future<String?> readBarcode({bool image = false}) async {
  final raw = image
      ? await device.invokeMethod<String>('readCode')
      : await device
          .invokeMethod<String>('scan', {'beep': stock.enabled('扫码提示音')});
  final code = raw?.trim();
  return code == null || code.isEmpty ? null : code;
}

RowData copyProfile(RowData p) => {
      for (final k in [
        'name',
        'brand',
        'spec',
        'category',
        'units',
        'pack',
        'barcode'
      ])
        k: p[k]
    };
Future<void> runAction(
        BuildContext c, RowData p, List<RowData> rows, String action) =>
    attempt(c, () async {
      final pid = p['id'] as int;
      switch (action) {
        case '新增批次':
          await go(c, EditPage(product: p));
          return;
        case '复制':
          await go(c, EditPage(seed: copyProfile(p)));
          return;
        case '详情':
          await go(
              c, Details(pid, rows.length == 1 ? rows.single['id'] : null));
          return;
        case '安全库存':
          await go(c, ThresholdPage(p));
          return;
        case '消耗':
          final active = rows
              .where((l) => l['qty'] > 0 && stateOf(l, stock.now) != '已过期')
              .toList();
          require(active.isNotEmpty, '没有可消耗的批次');
          await go(c, MovementPage(p, action, active));
          return;
      }
      if (!c.mounted) return;
      final row = await chooseLot(
          c,
          rows
              .where((l) => l['qty'] > 0 || ['补货', '调整'].contains(action))
              .toList());
      if (row == null || !c.mounted) return;
      if (action == '调拨') {
        require(stock.spaces.length > 1, '请先在空间管理新增目标空间');
        final sid = await choose<int>(c, '调入空间', {
          for (final s in stock.spaces)
            if (s['id'] != stock.space) s['id']: s['name']
        });
        if (sid == null || !c.mounted) return;
        final unit = units(p).keys.first;
        final input = await ask(c, '调拨数量（$unit）',
            numeric: true, value: decimal(row['qty']));
        if (input == null || !c.mounted) return;
        final q = quantity(input);
        require(q > 0 && q <= row['qty'], '调拨数量超过可用范围');
        if (await confirm(c, '确认调拨？',
            '${p["name"]} · ${decimal(q)}$unit\n${stock.spaceName} → ${stock.spaceLabel(sid)}\n在目标默认文件夹新建批次，保留日期和开封状态。')) {
          await stock.transfer(row['id'], sid, q);
          if (c.mounted) message(c, '已调拨至 ${stock.spaceLabel(sid)}');
        }
      } else {
        await go(c, MovementPage(p, action, [row]));
      }
    });

class ThresholdPage extends StatefulWidget {
  final RowData p;
  const ThresholdPage(this.p, {super.key});
  @override
  State<ThresholdPage> createState() => _ThresholdState();
}

class _ThresholdState extends State<ThresholdPage> {
  late final pid = widget.p['id'] as int, u = units(widget.p);
  int sid = 0;
  late String unit = u.keys.first;
  String low = '', high = '';
  int revision = 0;
  void load() {
    final b = stock.threshold(pid, sid);
    low = decimal(b?['low'] ?? 0);
    high = decimal(b?['high'] ?? 0);
    unit = u.keys.first;
    revision++;
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
      appBar: AppBar(title: Text('${ui("安全库存")} · ${widget.p["name"]}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        strip([
          for (final v in [0, stock.space])
            chip(
                v == 0 ? '商品默认' : stock.spaceName,
                sid == v,
                () => setState(() {
                      sid = v;
                      load();
                    }))
        ]),
        UiText(
            sid == 0
                ? '所有空间可沿用此值。合并计算只使用商品默认值。'
                : stock.bounds.any((b) => b['pid'] == pid && b['space'] == sid)
                    ? '已独立设置，合并计算时暂停使用。'
                    : '沿用商品默认值，保存后单独设置。',
            style: small),
        pick(
            '输入单位',
            unit,
            {for (final k in u.keys) k: k},
            (s) => attempt(c, () async {
                  String convert(String v) {
                    final n = quantity(v, u[unit]!);
                    require(n % u[s]! == 0, '不能精确换算，请使用基础单位');
                    return decimal(n ~/ u[s]!);
                  }

                  final a = convert(low), b = convert(high);
                  setState(() {
                    low = a;
                    high = b;
                    unit = s;
                    revision++;
                  });
                })),
        pair(
            field('补货下限', low, (v) => low = v,
                keyboard: number, key: ValueKey('a$revision')),
            field('积压上限', high, (v) => high = v,
                keyboard: number, key: ValueKey('b$revision'))),
        const UiText('0 表示不限制。达到下限或上限时在应用内提示，回到范围内后可重新触发。', style: small),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => attempt(c, () async {
                  await stock.setThreshold(pid, sid, quantity(low, u[unit]!),
                      quantity(high, u[unit]!));
                  if (c.mounted) Navigator.pop(c);
                }),
            child: const UiText('保存')),
        TextButton(
            onPressed: () => attempt(c, () async {
                  await stock.setThreshold(pid, sid, null, 0);
                  if (c.mounted) setState(load);
                }),
            child: UiText(sid == 0 ? '清除商品默认值' : '恢复默认'))
      ]));
}

class ShortcutsPage extends StatelessWidget {
  const ShortcutsPage({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (context, _) {
        final list = stock.shortcuts;
        void save(List<String> values) =>
            attempt(context, () => stock.saveSetting('shortcuts', values));
        return Scaffold(
            appBar: AppBar(title: const UiText('卡片快捷操作'), actions: [
              whiteAction('恢复默认', () {
                save(quickActions);
                stock.preference('multiLong', 0);
              })
            ]),
            body: ListView(padding: const EdgeInsets.all(12), children: [
              const UiText('按顺序显示已开启的操作。「多选」始终保留。', style: small),
              for (final s in [
                ...list,
                ...quickActions.where((s) => !list.contains(s))
              ])
                ListTile(
                    title: UiText(s),
                    leading: Checkbox(
                        value: list.contains(s),
                        onChanged: s == '多选'
                            ? null
                            : (v) => save(v == true
                                ? [...list, s]
                                : ([...list]..remove(s)))),
                    trailing: list.contains(s)
                        ? Row(mainAxisSize: MainAxisSize.min, children: [
                            for (final d in [-1, 1])
                              IconButton(
                                  icon: Icon(d < 0
                                      ? Icons.arrow_upward
                                      : Icons.arrow_downward),
                                  onPressed: list.indexOf(s) + d < 0 ||
                                          list.indexOf(s) + d >= list.length
                                      ? null
                                      : () {
                                          final a = [...list]..remove(s);
                                          a.insert(list.indexOf(s) + d, s);
                                          save(a);
                                        })
                          ])
                        : null)
            ]));
      });
}

String bulkTitle(List<RowData> rows) {
  final count = batchCount(rows);
  final detail = count == rows.length ? '' : '（${rows.length} 条）';
  return '批量操作 · $count 批$detail';
}

Future<bool> bulkDialog(BuildContext c, List<RowData> rows,
    {String? operation}) async {
  bool done = false;
  await attempt(c, () async {
    final op = operation ??
        await choose<String>(c, bulkTitle(rows), {
          for (final k in ['文件夹', '位置', '标签', '移除标签', '临期规则', '补货', '出库', '归档'])
            k: k == '标签' ? '添加标签' : k
        });
    if (op == null || !c.mounted) return;
    int? arg = 0;
    String detail = '';
    if (['补货', '出库'].contains(op)) {
      final bases = stock.totals(rows).keys;
      require(bases.length == 1, '请分开选择基础单位不同的商品');
      final each = rows.length == batchCount(rows) ? '每批' : '每条';
      final v = await ask(c, '$each$op数量（${bases.single}）', numeric: true);
      if (v == null) return;
      arg = quantity(v);
      detail = '$each $v${bases.single}，共 ${rows.length} 条';
    } else if (op != '归档') {
      final options = op == '临期规则'
          ? ruleOptions
          : <int, String>{
              if (op == '位置') 0: '清空位置',
              ...paths(op == '移除标签' ? '标签' : op)
            };
      require(options.isNotEmpty, '请先创建对应目录');
      arg = await choose(c, op, options);
      if (arg == null) return;
      detail = options[arg]!;
    } else {
      detail = '将所有选中批次的余量清零';
    }
    if (!c.mounted ||
        !await confirm(c, '确认批量$op？',
            '${stock.spaceName} · ${rows.map((r) => r["pid"]).toSet().length} 种 · ${batchCount(rows)} 批\n$detail\n${rows.map((r) => "${stock.product(r['pid'])['name']} #${r['id']}").take(6).join("、")}${rows.length > 6 ? "…" : ""}')) {
      return;
    }
    await stock.bulk({for (final r in rows) r['id']}, op, arg);
    done = true;
  });
  return done;
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanState();
}

class _ScanState extends State<ScanPage> {
  String mode = '入库', status = '尚未扫码';
  bool busy = false;
  int count = 0;
  Future<void> scan({bool image = false}) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, () async {
      final code = await readBarcode(image: image);
      if (!mounted || code == null || code.isEmpty) return;
      setState(() => status = '$code · 未提交');
      final p = await identify(context, code);
      if (!mounted) return;
      bool? ok;
      if (p == null) {
        if (stock.products.any((r) => r['barcode'] == code)) return;
        require(mode == '入库', '未找到此条码，没有改动库存');
        if (!await confirm(context, '未找到商品', '$code · 手动填写商品资料？')) return;
        if (!mounted) return;
        ok = await go<bool>(context, EditPage(seed: {'barcode': code}));
      } else {
        final lots = stock.batches(p['id']);
        String? action = mode;
        if (mode == '入库') {
          action = await choose(
              context,
              '${p["name"]} · $code',
              {
                '新增批次': '新增批次',
                if (lots.isNotEmpty) ...{'补货': '补货到已有批次', '详情': '查看详情'}
              },
              rawTitle: true);
        }
        if (action == null || !mounted) return;
        if (action == '详情') {
          await go(context, Details(p['id'], null));
          return;
        }
        if (action == '新增批次') {
          ok =
              await go<bool>(context, EditPage(product: p, formatOnOpen: true));
        } else {
          final row = await chooseLot(context,
              lots.where((l) => mode != '出库' || l['qty'] > 0).toList());
          if (row == null || !mounted) return;
          if (mode == '出库') {
            action = await choose(
                context, lotLabel(row), {'出库': '按数量出库', '归档': '整批归档 · 余量清零'});
            if (action == null || !mounted) return;
          }
          if (action == '归档') {
            if (!await confirm(context, '整批归档？', lotLabel(row))) return;
            await stock.change(p['id'], '归档', {row['id']: row['qty']},
                expected: {row['id']: row['qty']});
            ok = true;
          } else {
            ok = await go<bool>(context, MovementPage(p, action, [row]));
          }
        }
      }
      if (ok == true && mounted) {
        setState(() {
          count++;
          status = '$code · $mode成功';
        });
      }
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext c) => Scaffold(
      appBar: AppBar(title: const UiText('连续扫码')),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        Text(stock.spaceName, style: bold),
        const SizedBox(height: 12),
        SegmentedButton<String>(
            segments: [
              for (final k in ['入库', '出库', '调整'])
                ButtonSegment(value: k, label: UiText(k))
            ],
            selected: {
              mode
            },
            onSelectionChanged:
                busy ? null : (s) => setState(() => mode = s.single)),
        const SizedBox(height: 24),
        panel(Column(children: [
          const Icon(Icons.qr_code_scanner, size: 70, color: green),
          const SizedBox(height: 16),
          UiText(status, style: bold),
          UiText('本次已提交 $count 笔', style: small)
        ])),
        FilledButton(
            onPressed: busy ? null : scan,
            child: UiText(count == 0 ? '扫码$mode' : '继续扫码$mode')),
        TextButton.icon(
            onPressed: busy ? null : () => scan(image: true),
            icon: const Icon(Icons.image_search),
            label: const UiText('从图片识别条码')),
        const UiText('每次只识别一个条码，核对后提交。继续扫码前请换到下一件商品。', style: small)
      ]));
}

class Overview extends StatefulWidget {
  const Overview({super.key});
  @override
  State<Overview> createState() => _OverviewState();
}

class _OverviewState extends State<Overview> {
  int folder = 0;
  bool archived = false, direct = false;
  @override
  Widget build(BuildContext c) => ListenableBuilder(
      listenable: stock,
      builder: (c, _) {
        final rows = stock.filtered({
          'archived': archived,
          'direct': direct,
          if (folder != 0) 'folder': [folder]
        });
        final folders = stock
            .tree('文件夹', folder)
            .where((r) => !direct || r['parent'] == folder);
        return Scaffold(
            appBar: AppBar(title: Text('${ui("库存总览")} · ${stock.spaceName}')),
            body: ListView(padding: const EdgeInsets.all(12), children: [
              pick<int>('范围', folder, {0: '全部文件夹', ...paths('文件夹')},
                  (v) => setState(() => folder = v)),
              strip([
                chip('包含归档', archived,
                    () => setState(() => archived = !archived)),
                chip('包含子项', !direct, () => setState(() => direct = !direct))
              ]),
              panel(
                  Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        UiText(
                            '${rows.map((l) => l["pid"]).toSet().length} 种 · ${batchCount(rows)} 批 · ${folders.length} 个${folder == 0 ? "" : "子"}文件夹',
                            style: bold),
                        UiText(
                            stock
                                .totals(rows)
                                .entries
                                .map((e) => '${decimal(e.value)} ${e.key}')
                                .join('  /  '),
                            style: small)
                      ]),
                  accent: green),
              Row(children: [
                heading('安全库存 · 全部空间'),
                const Spacer(),
                TextButton(
                    onPressed: () => attempt(c, stock.markSeen),
                    child: const UiText('全部已读'))
              ]),
              if (stock.alerts.isEmpty)
                const UiText('目前没有超出范围的商品', style: small),
              for (final a in stock.alerts)
                panel(
                    ListTile(
                        title: UiText(
                            '${a["seen"] == 0 ? "● " : ""}${stock.product(a["pid"])["name"]} · ${a["side"]}'),
                        subtitle: UiText(
                            '${a["space"] == 0 ? "合计" : stock.spaceLabel(a["space"])} · ${amount(a["qty"], units(stock.product(a["pid"])))}'),
                        onTap: () =>
                            go(c, ThresholdPage(stock.product(a['pid'])))),
                    accent: Colors.orange),
              heading('批次明细'),
              for (final r in rows)
                panel(ListTile(
                    title: Text(stock.product(r['pid'])['name']),
                    subtitle: UiText(lotLabel(r)),
                    onTap: () => go(c, Details(r['pid'], r['id']))))
            ]));
      });
}

String timestamp(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);

class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});
  @override
  State<ActivityPage> createState() => _ActivityState();
}

class _ActivityState extends State<ActivityPage> {
  String from = '', to = '', action = '', word = '';
  bool all = false;
  late Future<List<RowData>> data;
  void reload() => data =
      stock.activity(from: from, to: to, word: word, all: all, action: action);
  @override
  void initState() {
    super.initState();
    reload();
    stock.addListener(refresh);
  }

  void refresh() => setState(reload);
  @override
  void dispose() {
    stock.removeListener(refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
      appBar: AppBar(title: const UiText('活动历史')),
      body: Column(children: [
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(children: [
              field('查商品、条码或备注', word, (v) {
                word = v;
                refresh();
              }),
              strip([
                chip(all ? '所有空间' : stock.spaceName, all, () {
                  all = !all;
                  refresh();
                }),
                chip(action == '' ? '全部操作 ▾' : action, true, () async {
                  final list = await stock.activity(all: true);
                  if (!c.mounted) return;
                  final v = await choose<String>(c, '操作类型', {
                    '': '全部操作',
                    for (final r in list) r['action']: r['action']
                  });
                  if (v != null && mounted) {
                    action = v;
                    refresh();
                  }
                })
              ]),
              Row(children: [
                for (final first in [true, false])
                  Expanded(
                      child: dateButton(
                          c, first ? '起始日期' : '截止日期', first ? from : to, (v) {
                    if (first) {
                      from = v;
                    } else {
                      to = v;
                    }
                    refresh();
                  })),
                IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      from = to = '';
                      refresh();
                    })
              ])
            ])),
        Expanded(
            child: FutureBuilder<List<RowData>>(
                future: data,
                builder: (c, s) {
                  if (s.hasError) return const Center(child: UiText('读取失败'));
                  if (!s.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (s.data!.isEmpty) {
                    return const Center(child: UiText('没有符合条件的流水'));
                  }
                  return ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: s.data!.length,
                      itemBuilder: (c, i) {
                        final r = s.data![i];
                        final pid = r['pid'] as int;
                        final p = stock.products
                            .where((p) => p['id'] == pid)
                            .firstOrNull;
                        if (p == null) return const SizedBox.shrink();
                        final ids = List<int>.from(jsonDecode(r['affected']));
                        final here = r['space'] == stock.space;
                        final lots = stock
                            .batches(pid)
                            .where((l) => ids.isEmpty || ids.contains(l['id']))
                            .toList();
                        return panel(Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              UiText(
                                  '${p["name"]} · ${r["action"]}${r["undone"] == 1 ? "（已撤销）" : ""}  ${r["delta"] > 0 ? "+" : ""}${decimal(r["delta"])}${units(p).keys.first}',
                                  style: bold),
                              UiText(
                                  '${timestamp(r["at"])} · ${stock.spaceLabel(r["space"])}',
                                  style: small),
                              UiText(r['detail']),
                              Wrap(children: [
                                if (here)
                                  for (final l in lots)
                                    TextButton(
                                        onPressed: () =>
                                            go(c, Details(pid, l['id'])),
                                        child: UiText('批次 #${l["id"]}')),
                                if (!here)
                                  TextButton(
                                      onPressed: () =>
                                          go(c, const Manage('空间')),
                                      child: const UiText('切换空间')),
                                if (here &&
                                    r['prior'] != null &&
                                    (r['prior'] != '[]' ||
                                        r['peer'] != null ||
                                        stock.allLots.any((l) =>
                                            l['pid'] == pid &&
                                            l['space'] != stock.space)))
                                  TextButton(
                                      onPressed: () => attempt(c, () async {
                                            if (await confirm(
                                                c,
                                                '撤销${r["action"]}？',
                                                r['peer'] == null
                                                    ? '恢复该商品操作前的库存。'
                                                    : '两个空间会一起恢复。')) {
                                              await stock.undo(pid, r['id']);
                                            }
                                          }),
                                      child: const UiText('撤销'))
                              ])
                            ]));
                      });
                }))
      ]));
}
