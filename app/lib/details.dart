part of 'main.dart';

/// P02 从商品进入可跨批扣减，从单批次进入可定向操作。
class Details extends StatelessWidget {
  final int pid;
  final int? batch;
  const Details(this.pid, this.batch, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (context, _) {
        final candidates = stock.products.where((p) => p['id'] == pid);
        if (candidates.isEmpty) return const Scaffold();
        final p = candidates.first, u = units(p), all = stock.batches(pid);
        if (all.isEmpty) {
          return Scaffold(
              appBar: AppBar(title: Text(p['name'])),
              body: const Center(child: UiText('此空间已无批次')));
        }
        final selected = all.where((l) => l['id'] == batch).firstOrNull;
        final current = selected ??
            all.firstWhere(
                (l) => l['qty'] > 0 && stateOf(l, stock.now) != '已过期',
                orElse: () => all.firstWhere((l) => l['qty'] > 0,
                    orElse: () => all.first));
        final single = selected != null || all.length == 1;
        final q = single ? current['qty'] as int : sumLots(all);
        final available = all
            .where((l) => l['qty'] > 0 && stateOf(l, stock.now) != '已过期')
            .toList();
        final canUse = single
            ? stateOf(current, stock.now) != '已过期' && q > 0
            : available.isNotEmpty;
        final state = stateOf(current, stock.now);
        final cost = LotCost(current),
            values = inventoryValues(single ? [current] : all);
        final perUse = cost.perUse, perDay = cost.perDay(today());
        final images = photos(p);
        void edit() => go(context, EditPage(product: p, lot: current));
        Future<void> doAction(String action) async {
          if (['复制', '调拨', '安全库存'].contains(action)) {
            await runAction(context, p, single ? [current] : all, action);
            return;
          }
          if (action == '新增批次') {
            go(context, EditPage(product: p));
            return;
          }
          if (action == '消耗') {
            go(context,
                MovementPage(p, action, single ? [current] : available));
            return;
          }
          final options = all
              .where((l) =>
                  (l['qty'] > 0 || ['调整', '补货'].contains(action)) &&
                  (action != '开封' || l['opened'] == ''))
              .toList();
          if (options.isEmpty) {
            message(context, '没有可操作的批次');
            return;
          }
          final l = single
              ? current
              : options.length == 1
                  ? options.first
                  : await choose<RowData>(context, '选择批次', {
                      for (final v in options)
                        v: joinInfo(
                            [lotTitle(v), v['expiry'], amount(v['qty'], u)])
                    });
          if (context.mounted && l != null) {
            go(context, MovementPage(p, action, [l]));
          }
        }

        return Scaffold(
            appBar: AppBar(title: Text(p['name']), actions: [
              whiteAction('编辑', edit),
              PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'unit') {
                      final value = await choose<String>(context, '库存显示单位',
                          {'': '组合（默认）', for (final k in u.keys) k: k});
                      if (value != null && context.mounted) {
                        await attempt(context,
                            () => stock.saveSetting('unit$pid', value));
                      }
                      return;
                    }
                    if (v == 'pin') {
                      await attempt(context, () => stock.pin(p));
                      return;
                    }
                    if (v == 'archive') {
                      if (await confirm(context, '归档本条记录？',
                              '归档将移出在用库存并保留原余量，可在「归档与回收站」恢复。') &&
                          context.mounted) {
                        await attempt(
                            context,
                            () => stock.change(pid, '归档', {current['id']: q},
                                expected: {current['id']: q}));
                      }
                      return;
                    }
                    if (await moveToBin(context, single ? [current] : all) &&
                        context.mounted) {
                      Navigator.popUntil(context, (route) => route.isFirst);
                    }
                  },
                  itemBuilder: (_) => [
                        const PopupMenuItem(
                            value: 'unit', child: UiText('库存显示单位')),
                        PopupMenuItem(
                            value: 'pin',
                            child: UiText(p['pin'] == 1 ? '取消置顶' : '置顶商品')),
                        if (single && q > 0)
                          const PopupMenuItem(
                              value: 'archive', child: UiText('归档')),
                        PopupMenuItem(
                            value: 'delete',
                            child: UiText(single ? '移入回收站' : '当前空间全部批次移入回收站',
                                style: const TextStyle(color: Colors.red)))
                      ])
            ]),
            body: ListView(padding: EdgeInsets.zero, children: [
              ColoredBox(
                  color: green,
                  child: Row(children: [
                    metric(
                        current['expiry'] == ''
                            ? '—'
                            : current['expiry'].substring(5),
                        single ? '到期日' : '最近到期'),
                    metric(
                        current['expiry'] == ''
                            ? '—'
                            : '${days(stock.now, current['expiry'])} 天',
                        '剩余'),
                    metric(amount(q, u), single ? '数量' : '总库存')
                  ])),
              Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (images.isNotEmpty)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: strip([
                                for (final path in images)
                                  Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: InkWell(
                                          onTap: () => showDialog(
                                              context: context,
                                              builder: (c) => Dialog(
                                                  child: InteractiveViewer(
                                                      child: Image.file(
                                                          File(path))))),
                                          child: photo(path, size: 82)))
                              ])),
                        panel(
                            Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Expanded(
                                        child: UiText(
                                            single ? '保质期信息' : '最近到期批次',
                                            style: bold)),
                                    pill(state)
                                  ]),
                                  UiText(
                                      joinInfo([
                                        lotTitle(current),
                                        '生产 ${pretty(displayDate(current, 'made'))}',
                                        if (current['life'] > 0)
                                          '保质期 ${current['life']}${current['lifeUnit']}'
                                      ]),
                                      style: small),
                                  UiText(
                                      '到期 ${pretty(displayDate(current))}${current['opened'] != '' ? '（开封后）' : current['auto'] == 1 ? '（自动计算）' : '（手动）'}',
                                      style: small),
                                  UiText(
                                      '临期 ${pretty(current['critical'])} · ${stock.ruleFor(current).name}',
                                      style: small),
                                  UiText(
                                      joinInfo([
                                        current['opened'] == ''
                                            ? '未开封'
                                            : '已开封 ${displayDate(current, 'opened')}${isPortion(current) ? "" : " · 未记录分份明细"}',
                                        if (current['period'] > 0)
                                          '开封后 ${current['period']}${current['periodUnit']}',
                                        if (current['parent'] > 0)
                                          '来自 #${current['parent']}'
                                      ]),
                                      style: small),
                                ]),
                            accent: colors[state]!),
                        panel(Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const UiText('商品与批次资料', style: bold),
                              Text(
                                  joinInfo([
                                    info(p),
                                    p['barcode'],
                                    stock.spaceName,
                                    stock.path(current['folder']),
                                    stock.path(current['location']),
                                    ...tagsOf(current).map(stock.path),
                                    current['place'],
                                    current['source'],
                                    if (current['supplier'] != '')
                                      '${ui("供应商")} ${current['supplier']}',
                                    current['bought'],
                                    if (p['rating'] > 0)
                                      ui('评分 ${p['rating']} 星'),
                                    if (p['capacity'] != '')
                                      '${ui("容量")} ${p['capacity']}',
                                    if (p['listPrice'] != '')
                                      '${ui("标价")} ${p['listCurrency']} ${p['listPrice']}',
                                    p['description'],
                                    current['note']
                                  ]),
                                  style: small),
                              UiText(
                                  joinInfo([
                                    for (final e in u.entries)
                                      if (e.value > 1)
                                        '1${e.key} = ${e.value}${u.keys.first}',
                                    p['pack'] == ''
                                        ? '不开启开封管理'
                                        : '开封单位 · ${p['pack']}'
                                  ]),
                                  style: small)
                            ])),
                        if (values.isNotEmpty ||
                            current['paid'] != '' ||
                            current['uses'] > 0)
                          panel(Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final v in values.entries)
                                  UiText('库存价值 ${v.key} ${v.value}',
                                      style: bold),
                                UiText(
                                    '批次 #${current["id"]} · ${cost.currency}',
                                    style: small),
                                if (current['paid'] != '')
                                  UiText(
                                      '原购入 ${current["paid"]} / ${decimal(current["purchaseQty"])}${u.keys.first}'),
                                if (cost.unitPrice != null)
                                  UiText(
                                      '单价 ${cost.unitPrice} / ${u.keys.first}'),
                                if (perUse != null) UiText('单次成本 $perUse'),
                                if (perDay != null) UiText('日均成本 $perDay'),
                                Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      UiText('已使用 ${current["uses"]} 次'),
                                      TextButton(
                                          onPressed: () =>
                                              attempt(context, () async {
                                                await stock.save(p, {
                                                  ...current,
                                                  'uses': current['uses'] + 1
                                                });
                                              }),
                                          child: const UiText('使用次数 +1'))
                                    ])
                              ])),
                        heading('库存操作'),
                        Wrap(spacing: 8, children: [
                          for (final s in [
                            '新增批次',
                            if (canUse) '消耗',
                            '补货',
                            if (q > 0) '丢弃',
                            if (q > 0 &&
                                p['pack'] != '' &&
                                (!single || current['opened'] == ''))
                              '开封',
                            if (q > 0) '拆分',
                            '调整',
                            if (q > 0) ...['调拨', '售出', '转让', '借出'],
                            '复制',
                            '安全库存'
                          ])
                            ActionChip(
                                label: UiText(s),
                                onPressed: () => doAction(s),
                                shape: const StadiumBorder())
                        ]),
                        if (batch == null) ...[
                          heading('全部批次 · ${batchCount(all)}'),
                          for (final l in all)
                            panel(
                                Row(children: [
                                  Expanded(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                        UiText(
                                            joinInfo([
                                              lotTitle(l),
                                              amount(l['qty'], u)
                                            ]),
                                            style: bold),
                                        UiText(
                                            joinInfo([
                                              l['expiry'],
                                              remain(l),
                                              if (l['opened'] != '')
                                                isPortion(l)
                                                    ? '已开封'
                                                    : '已开封 · 未记录分份明细'
                                            ]),
                                            style: small)
                                      ])),
                                  pill(stateOf(l, stock.now)),
                                  const Icon(Icons.chevron_right, color: muted)
                                ]),
                                accent: colors[stateOf(l, stock.now)]!,
                                onTap: () => go(context, Details(pid, l['id'])))
                        ],
                        heading('库存活动 · 全部批次'),
                        FutureBuilder<List<RowData>>(
                            future: stock.history(pid),
                            builder: (context, snap) {
                              if (!snap.hasData) {
                                return UiText(snap.hasError ? '读取失败' : '读取中…');
                              }
                              final rows = snap.data!;
                              return Column(children: [
                                for (final v in rows)
                                  ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(Icons.circle,
                                          size: 12, color: green),
                                      title: UiText(joinInfo([
                                        v['action'],
                                        if (v['delta'] != 0)
                                          (v['delta'] > 0 ? '+' : '−') +
                                              amount(
                                                  (v['delta'] as int).abs(), u),
                                        if (v['undone'] == 1) '已撤销'
                                      ])),
                                      subtitle: UiText(
                                          '${v['detail']}\n${DateTime.fromMillisecondsSinceEpoch(v['at']).toString().substring(0, 16)}',
                                          style: small),
                                      trailing: v['id'] == rows.first['id'] &&
                                              v['prior'] != null &&
                                              v['prior'] != '[]'
                                          ? TextButton(
                                              onPressed: () async {
                                                if (await confirm(
                                                        context,
                                                        '撤销最近一次库存操作？',
                                                        '将恢复相关批次与库存数量，商品档案保持不变。') &&
                                                    context.mounted) {
                                                  final ok = await attempt(
                                                      context,
                                                      () => stock.undo(
                                                          pid, v['id']));
                                                  if (ok &&
                                                      context.mounted &&
                                                      batch != null &&
                                                      !stock.lots.any((b) =>
                                                          b['id'] == batch)) {
                                                    Navigator.pop(context);
                                                  }
                                                }
                                              },
                                              child: const UiText('撤销'))
                                          : null)
                              ]);
                            }),
                        heading('提醒计划'),
                        panel(const UiText('每日汇总临期和已过期的在用批次，可在「我的」设置提醒时间。',
                            style: small)),
                        if (single && q == 0)
                          TextButton(
                              onPressed: () => go(context, const ArchivePage()),
                              child: const UiText('已归档 · 打开归档与回收站'))
                      ]))
            ]));
      });
}

class MovementPage extends StatefulWidget {
  final RowData p;
  final String action;
  final List<RowData> lots;
  const MovementPage(this.p, this.action, this.lots, {super.key});
  @override
  State<MovementPage> createState() => _MovementState();
}

class _MovementState extends State<MovementPage> {
  late final u = units(widget.p);
  late final base = u.keys.first;
  late String unit = widget.p['pack'] == '' ? base : widget.p['pack'];
  int inputVersion = 0;
  String input = '1', reason = '', error = '';
  bool busy = false;
  int version = 0;
  Map<int, int> plan = {};
  final manual = <int, String>{};
  String get action => widget.action;
  String afterText(RowData l) {
    final entry = manual[l['id']];
    try {
      final q = entry == null ? plan[l['id']] ?? 0 : quantity(entry);
      final left = l['qty'] - q;
      return left < 0 ? '超过当前余量' : '扣后 ${amount(left, u)}';
    } on FormatException {
      return '请检查数量';
    }
  }

  void calculate() {
    version++;
    manual.clear();
    try {
      final q = quantity(input, u[unit]!);
      require(q > 0 || action == '调整', '数量须大于零');
      plan = action == '消耗'
          ? recommend(widget.lots, q, today(), order: stock.priority)
          : {widget.lots.first['id']: q};
      error = '';
    } catch (e) {
      plan = {};
      error = friendly(e);
    }
  }

  @override
  void initState() {
    super.initState();
    if (action == '消耗' &&
        widget.lots.length == 1 &&
        widget.lots.first['opened'] != '') {
      unit = base;
    }
    if (action == '调整') {
      unit = base;
      input = decimal(widget.lots.first['qty']);
    }
    calculate();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() => busy = true);
    final ok = await attempt(context, () async {
      require(error.isEmpty, error);
      final values = {...plan};
      for (final entry in manual.entries) {
        values[entry.key] = quantity(entry.value);
      }
      require(
          values.values.fold<int>(0, (a, b) => a + b) ==
              quantity(input, u[unit]!),
          '分配合计与消耗数量不一致');
      if (action == '消耗') values.removeWhere((k, v) => v == 0);
      await stock.change(widget.p['id'], action, values,
          reason: reason,
          expected: {for (final l in widget.lots) l['id']: l['qty']});
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: Text('${ui(action)} · ${widget.p['name']}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        UiText('当前库存  ${amount(sumLots(widget.lots), u)}', style: bold),
        if (action == '消耗')
          UiText('优先已开封，再按 ${stock.priority.join(" → ")} 推荐。已排除过期库存。',
              style: small),
        if (action == '开封')
          const UiText('部分开封会拆分批次，开封后的到期日不会晚于原到期日。', style: small),
        pair(
            field(
                action == '调整' ? '调整后余量' : '$action数量',
                input,
                (v) => setState(() {
                      input = v;
                      calculate();
                    }),
                keyboard: number,
                key: ValueKey('$unit-$inputVersion')),
            pick(
                '单位',
                unit,
                {for (final s in u.keys) s: s},
                (v) => setState(() {
                      unit = v;
                      calculate();
                    })),
            first: 2),
        if (['消耗', '丢弃', '开封', '出库', '售出', '借出', '转让'].contains(action))
          Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                  onPressed: () => setState(() {
                        inputVersion++;
                        unit = base;
                        input = decimal(sumLots(widget.lots));
                        calculate();
                      }),
                  child: UiText('全部$action'))),
        if (error != '')
          UiText(error, style: const TextStyle(color: Colors.red)),
        if (action == '消耗' && error.isEmpty) ...[
          Row(children: [
            Expanded(child: heading('扣减明细 · 可按 $base 调整')),
            TextButton(
                onPressed: () => setState(calculate),
                child: const UiText('恢复推荐'))
          ]),
          for (final l in [
            ...plan.keys
                .map((id) => widget.lots.firstWhere((l) => l['id'] == id)),
            ...widget.lots.where((l) => !plan.containsKey(l['id']))
          ])
            panel(pair(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  UiText(lotTitle(l), style: bold),
                  UiText(
                      joinInfo([
                        remain(l),
                        if (l['opened'] != '')
                          isPortion(l) ? '已开封' : '已开封 · 未记录分份明细'
                      ]),
                      style: small),
                  UiText('余 ${amount(l['qty'], u)} · ${afterText(l)}',
                      style: small)
                ]),
                field(
                    '扣减 $base',
                    manual[l['id']] ?? decimal(plan[l['id']] ?? 0),
                    (v) => setState(() => manual[l['id']] = v),
                    keyboard: number,
                    key: ValueKey('$version-${l['id']}')),
                first: 2)),
          if (widget.p['pack'] != '')
            UiText('不足一${widget.p['pack']}的用量会自动开封，单独记录剩余量。', style: small)
        ],
        field('备注', reason, (s) => reason = s, hint: '选填'),
        const SizedBox(height: 24),
        FilledButton(
            onPressed: busy || error != '' ? null : submit,
            child: UiText('确认$action'))
      ]));
}
