part of 'main.dart';

class AuditsPage extends StatefulWidget {
  const AuditsPage({super.key});
  @override
  State<AuditsPage> createState() => _AuditsPageState();
}

class _AuditsPageState extends State<AuditsPage> {
  String dateFilter = '';
  late Future<List<RowData>> data = stock.audits();
  void reload() => setState(() => data = stock.audits());
  Future<void> open(int id) async {
    await go(context, AuditPage(id));
    if (mounted) reload();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
      appBar: AppBar(title: const UiText('库存盘点'), actions: [
        whiteAction(
            '新建',
            () => attempt(c, () async {
                  final name = await ask(c, '盘点名称',
                      value: '${stock.spaceName} ${today()}');
                  if (name == null) return;
                  await stock.beginCount(name);
                  final latest = (await stock.audits()).first;
                  if (mounted) {
                    reload();
                    await open(latest['id']);
                  }
                }))
      ]),
      body: FutureBuilder<List<RowData>>(
          future: data,
          builder: (c, s) {
            if (s.hasError) return const Center(child: UiText('盘点读取失败'));
            if (!s.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final rows = s.data!.where((r) =>
                timestamp(r['created']).startsWith(dateFilter) ||
                (r['finished'] != null &&
                    timestamp(r['finished']).startsWith(dateFilter)));
            return ListView(padding: const EdgeInsets.all(14), children: [
              UiText('${stock.spaceName} · 盘点时请暂停出入库。开始后按批次录入，确认完结才会改变库存。',
                  style: small),
              Row(children: [
                dateButton(c, '按开始或结束日期筛选', dateFilter,
                    (v) => setState(() => dateFilter = v)),
                if (dateFilter.isNotEmpty)
                  IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => dateFilter = ''))
              ]),
              if (rows.isEmpty) heading('暂无盘点记录'),
              for (final r in rows)
                panel(ListTile(
                    title: Text(r['name']),
                    subtitle: UiText(joinInfo([
                      timestamp(r['created']),
                      if (r['finished'] != null)
                        '结束 ${timestamp(r['finished'])}'
                    ])),
                    trailing: UiText(r['status']),
                    onTap: () => open(r['id'])))
            ]);
          }));
}

class AuditPage extends StatefulWidget {
  final int id;
  const AuditPage(this.id, {super.key});
  @override
  State<AuditPage> createState() => _AuditState();
}

class _AuditState extends State<AuditPage> {
  int get id => widget.id;
  String status = '';
  List<RowData> rows = [];
  bool busy = false;
  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final audit = (await stock.audits()).firstWhere((a) => a['id'] == id);
    final lines = await stock.lines(id);
    if (mounted) {
      setState(() {
        status = audit['status'];
        rows = lines;
      });
    }
  }

  Future<void> run(Future<void> Function() fn) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, () async {
      await fn();
      await reload();
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> edit(RowData line, {bool scan = false}) async {
    final v = await ask(
        context, '${line["name"]} #${line["lid"]} · 实盘${line["unit"]}',
        value: decimal(line['actual'] ?? line['book']), numeric: true);
    if (v != null) {
      await stock.recordCount(id, line['lid'], quantity(v), scan: scan);
    }
  }

  Future<void> scan() async {
    final code = await readBarcode();
    if (!mounted || code == null || code.isEmpty) return;
    final p = await identify(context, code);
    if (!mounted) return;
    if (p == null && stock.products.any((p) => p['barcode'] == code)) return;
    require(p != null, '条码未匹配');
    final matching = rows.where((r) => r['pid'] == p!['id']);
    require(matching.isNotEmpty, '不在本次盘点范围');
    final choice = await chooseLot(
        context,
        stock
            .batches(p!['id'])
            .where((l) => matching.any((r) => r['lid'] == l['id']))
            .toList());
    if (choice == null || !mounted) return;
    final line = matching.firstWhere((r) => r['lid'] == choice['id']);
    require(line['actual'] == null, '已录入，请在列表中手动修改');
    await edit(line, scan: true);
  }

  @override
  Widget build(BuildContext c) {
    final active = status == '进行中', paused = status == '已暂停';
    final counted = rows.where((r) => r['actual'] != null);
    final diff = counted.where((r) => r['actual'] != r['book']).length;
    return Scaffold(
        appBar: AppBar(title: UiText('盘点 #$id · $status')),
        body: Column(children: [
          Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                UiText('已盘 ${counted.length} / ${rows.length} 批 · 差异 $diff 批',
                    style: bold),
                if (rows.isNotEmpty)
                  LinearProgressIndicator(value: counted.length / rows.length),
                if (active || paused)
                  strip([
                    for (final v in [
                      if (active) ...['扫码', '暂停', '完结'] else '恢复',
                      '取消盘点'
                    ])
                      TextButton(
                          onPressed: busy
                              ? null
                              : () => run(() async {
                                    if (v == '扫码') {
                                      await scan();
                                      return;
                                    }
                                    if (v == '完结' &&
                                        !await confirm(c, '确认完结？',
                                            '将按实盘数调整 $diff 批库存，并生成差异流水。')) {
                                      return;
                                    }
                                    if (v == '取消盘点' &&
                                        (!c.mounted ||
                                            !await confirm(
                                                c, '取消本次盘点？', '保留记录，不调整库存。'))) {
                                      return;
                                    }
                                    await stock.countStatus(
                                        id,
                                        {
                                          '暂停': '已暂停',
                                          '恢复': '进行中',
                                          '完结': '已完成',
                                          '取消盘点': '已取消'
                                        }[v]!);
                                  }),
                          child: UiText(v))
                  ])
              ])),
          Expanded(
              child: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: rows.length,
                  itemBuilder: (c, i) {
                    final r = rows[i];
                    final d = r['actual'] == null
                        ? null
                        : (r['actual'] as int) - (r['book'] as int);
                    return panel(
                        ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text('${r["name"]} · #${r["lid"]}'),
                            subtitle: UiText(
                                '账面 ${decimal(r["book"])}${r["unit"]} · 实盘 ${d == null ? "待录入" : decimal(r["actual"]) + r["unit"]}'),
                            trailing: UiText(d == null
                                ? (active ? '录入' : '—')
                                : d == 0
                                    ? '相符'
                                    : '${d > 0 ? "盘盈" : "盘亏"} ${decimal(d.abs())}'),
                            onTap: active && !busy
                                ? () => run(() => edit(r))
                                : null),
                        accent: d == null
                            ? muted
                            : d == 0
                                ? green
                                : Colors.orange);
                  }))
        ]));
  }
}
