part of 'main.dart';

class StatsPage extends StatefulWidget {
  const StatsPage({super.key});
  @override
  State<StatsPage> createState() => _StatsState();
}

typedef _Report = (MovementTotals, List<DailyCount>);

class _StatsState extends State<StatsPage> {
  int window = 30;
  String tab = '总览';
  late Future<_Report> report;
  @override
  void initState() {
    super.initState();
    report = read();
    stock.addListener(update);
  }

  @override
  void dispose() {
    stock.removeListener(update);
    super.dispose();
  }

  Future<_Report> read() async {
    final selected = window;
    return (
      await stock.movementTotals(selected),
      await stock.dailyCounts(selected)
    );
  }

  void update() {
    if (mounted) setState(() => report = read());
  }

  String quantities(List<RowData> rows) => stock
      .totals(rows)
      .entries
      .map((e) => '${decimal(e.value)} ${e.key}')
      .join(' · ');
  String valueText(List<RowData> rows) => inventoryValues(rows)
      .entries
      .map((e) => '${e.key} ${e.value}')
      .join(' · ');
  void inspect(String title, List<RowData> rows,
      {bool ledger = false, bool raw = false}) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (c) => SafeArea(
            child: SizedBox(
                height: MediaQuery.sizeOf(c).height * .66,
                child: Column(children: [
                  if (raw)
                    Text(title, style: bold)
                  else
                    UiText(title, style: bold),
                  if (rows.isEmpty) const UiText('暂无明细', style: small),
                  Expanded(
                      child: ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (c, i) {
                            final r = rows[i], p = stock.product(r['pid']);
                            final note = ledger
                                ? '${timestamp(r["at"])} · ${r["action"]} · ${decimal(r["delta"])} ${units(p).keys.first}\n${r["detail"]}'
                                : joinInfo([
                                    lotLabel(r),
                                    valueText([r])
                                  ]);
                            return ListTile(
                                title: Text(p['name']),
                                subtitle: UiText(note),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () {
                                  Navigator.pop(c);
                                  go(
                                      context,
                                      Details(
                                          r['pid'], ledger ? null : r['id']));
                                });
                          }))
                ]))));
  }

  Widget link(String title, String sub, List<RowData> rows,
          {bool ledger = false, bool raw = false}) =>
      ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          title: raw ? Text(title, style: bold) : UiText(title, style: bold),
          subtitle: UiText(sub, style: small),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => inspect(title, rows, ledger: ledger, raw: raw));

  List<Widget> overview(List<RowData> rows, MovementTotals totals) {
    final all = batchCount(rows);
    final expired =
        rows.where((l) => stateOf(l, stock.now) == '已过期').map(batchId).toSet();
    final near = rows
        .where((l) =>
            stateOf(l, stock.now) == '临期' && !expired.contains(batchId(l)))
        .toList();
    final values = valueText(rows);
    return [
      panel(
          Column(children: [
            link('${rows.map((l) => l["pid"]).toSet().length} 种 · $all 批',
                rows.isEmpty ? '暂无在用库存' : quantities(rows), rows),
            link(
                '临期率 ${all == 0 ? "—" : "${(100 * batchCount(near) / all).toStringAsFixed(1)}%"}',
                '${batchCount(near)} 批临期 / $all 批在用',
                near),
            link('当前库存价值', values.isEmpty ? '暂无已计价库存' : values,
                rows.where((l) => LotCost(l).priced).toList()),
          ]),
          accent: green),
      heading('按分类'),
      for (final e in stock.categoryRows().entries)
        link(
            '${e.key == '未分类' ? ui(e.key) : e.key} · ${ui('${batchCount(e.value)} 批')}',
            joinInfo([quantities(e.value), valueText(e.value)]),
            e.value,
            raw: true),
      for (final kind in ['消耗', '丢弃']) ...[
        heading('本期$kind最多'),
        if (totals.unitNames(kind).isEmpty)
          const UiText('本期没有对应流水', style: small),
        for (final u in totals.unitNames(kind))
          for (final p in totals.top(kind, u))
            link(
                stock.product(p.key)['name'],
                '${decimal(p.value)} $u',
                totals
                    .matching(kind, u)
                    .where((m) => m['pid'] == p.key)
                    .toList(),
                ledger: true,
                raw: true)
      ]
    ];
  }

  List<Widget> values(List<RowData> rows) {
    final unknown = rows.where((l) => !LotCost(l).priced).toList();
    final totals = inventoryValues(rows);
    return [
      const UiText('按当前余量和基础单位计价，包含已过期库存。币种分别汇总，不换算汇率。', style: small),
      for (final e in totals.entries)
        panel(
            link(
                '${e.key} ${e.value}',
                '查看计价构成',
                rows
                    .where((l) => l['currency'] == e.key && LotCost(l).priced)
                    .toList()),
            accent: green),
      link('未计价 ${batchCount(unknown)} 批', '未填或为零的价格不纳入金额', unknown),
      heading('按文件夹'),
      for (final id in rows.map((l) => l['folder'] as int).toSet())
        folder(id, rows.where((l) => l['folder'] == id).toList())
    ];
  }

  Widget folder(int id, List<RowData> rows) {
    final label = valueText(rows);
    return link(stock.path(id), label.isEmpty ? '未计价' : label, rows, raw: true);
  }

  List<Widget> flows(MovementTotals totals) {
    return [
      const UiText('按周一分组，首尾周只统计所选日期。出库计入消耗，调拨单列，已撤销的不计。', style: small),
      if (totals.groups.isEmpty)
        const Padding(padding: EdgeInsets.all(24), child: UiText('本期没有对应流水')),
      for (final kind in outbound.values.toSet())
        for (final u in totals.unitNames(kind))
          panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            link(
                '$kind · ${decimal(MovementTotals.total(totals.matching(kind, u)))} $u',
                '查看全部流水',
                totals.matching(kind, u),
                ledger: true),
            for (final week in totals.weekly(kind, u).entries)
              InkWell(
                  onTap: () => inspect('$kind · ${week.key} 当周', week.value,
                      ledger: true),
                  child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            UiText(
                                '${week.key} 当周 · ${decimal(MovementTotals.total(week.value))} $u',
                                style: small),
                            const SizedBox(height: 5),
                            LinearProgressIndicator(
                                value: MovementTotals.total(week.value) /
                                    MovementTotals.total(
                                        totals.matching(kind, u)),
                                color: kind == '丢弃' ? Colors.deepOrange : green)
                          ])))
          ]))
    ];
  }

  List<Widget> trends(List<DailyCount> data) {
    final high = data.fold<int>(1, (a, b) => b.active > a ? b.active : a);
    return [
      const UiText(
          '趋势从本版首次打开起记录。当天保留最近一次观测，无记录的日期留空。超过 90 天按周取最后一次观测，最多显示 90 个点。',
          style: small),
      if (data.isEmpty) const UiText('该时段没有观测记录'),
      if (data.isNotEmpty)
        panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Wrap(spacing: 12, children: [
            UiText('● 在用', style: TextStyle(color: green)),
            UiText('● 临期', style: TextStyle(color: Colors.deepOrange)),
            UiText('● 已过期', style: TextStyle(color: Colors.red))
          ]),
          const SizedBox(height: 12),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final d in data)
                  SizedBox(
                      width: 66,
                      child: Column(children: [
                        Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (final item in [
                                (d.active, green),
                                (d.near, Colors.deepOrange),
                                (d.expired, Colors.red)
                              ])
                                Container(
                                    width: 12,
                                    height: 118 * item.$1 / high,
                                    color: item.$2,
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 1))
                            ]),
                        UiText(d.when.substring(5), style: small)
                      ]))
              ]))
        ])),
      for (final d in data.reversed)
        ListTile(
            title: UiText(d.when),
            subtitle:
                UiText('在用 ${d.active} · 临期 ${d.near} · 已过期 ${d.expired} 批'))
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rows = stock.lots.where((l) => l['qty'] > 0).toList();
    return Scaffold(
        appBar: AppBar(title: Text('${ui("统计")} · ${stock.spaceName}')),
        body: Column(children: [
          strip([
            for (final t in ['总览', '库存趋势', '消耗与丢弃', '价值'])
              chip(t, tab == t, () => setState(() => tab = t))
          ]),
          if (tab != '价值')
            strip([
              for (final e in statsWindows.entries)
                chip(e.value, e.key == window, () {
                  window = e.key;
                  update();
                })
            ]),
          Expanded(
              child: FutureBuilder<_Report>(
                  future: report,
                  builder: (c, state) {
                    if (state.hasError) {
                      return Center(
                          child: TextButton(
                              onPressed: update,
                              child: const UiText('读取失败，点此重试')));
                    }
                    if (state.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final (totals, data) = state.requireData;
                    return ListView(
                        key: ValueKey((tab, window)),
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                        children: switch (tab) {
                          '价值' => values(rows),
                          '消耗与丢弃' => flows(totals),
                          '库存趋势' => trends(data),
                          _ => overview(rows, totals)
                        });
                  }))
        ]));
  }
}
