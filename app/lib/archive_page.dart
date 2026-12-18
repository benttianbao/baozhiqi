part of 'main.dart';

Future<void> cleanRetiredImages({bool empty = false}) async {
  final paths =
      empty ? await stock.emptyRecycleBin() : await stock.purgeExpired();
  for (final path in paths) {
    await removeFile(path);
  }
}

Future<bool> moveToBin(BuildContext c, List<RowData> rows) async {
  if (rows.isEmpty) return false;
  final name = stock.product(rows.first['pid'])['name'];
  final accepted = await confirm(c, '移入回收站？',
      '$name · ${stock.spaceName} · ${rows.length} 条记录\n30 天内可恢复到原空间，之后会永久清理。其他空间不受影响。',
      yes: '移入回收站');
  if (!accepted || !c.mounted) return false;
  return attempt(c, () => stock.softDelete(rows));
}

class ArchivePage extends StatefulWidget {
  const ArchivePage({super.key, this.initial = 0});
  final int initial;
  @override
  State<ArchivePage> createState() => _ArchiveState();
}

class _ArchiveState extends State<ArchivePage> {
  String order = '最近归档', query = '';
  bool busy = false;
  Future<void> act(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await attempt(context, operation);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> recover(RowData l) async {
    final p = stock.product(l['pid']);
    if (l['archiveQty'] == 0) {
      await go(context, MovementPage(p, '补货', [l]));
    } else if (await confirm(context, '恢复到在用库存？',
        '${p["name"]} · ${lotTitle(l)}\n恢复归档前余量 ${amount(l["archiveQty"], units(p))}，保留原到期日。',
        yes: '恢复')) {
      await stock.restoreArchive(l);
    }
  }

  Future<void> clear() async {
    if (!await confirm(context, '清空当前空间的回收站？',
        '${stock.spaceName} · 共 ${stock.recycled.length} 条记录。永久删除后无法恢复，其他空间不受影响。',
        yes: '永久删除')) return;
    await cleanRetiredImages(empty: true);
  }

  Widget record(RowData l, bool deleted) {
    final p = stock.profile(l['pid']);
    final when = DateTime.fromMillisecondsSinceEpoch(
        l[deleted ? 'deletedAt' : 'archivedAt']);
    final kept = l['archiveQty'] as int;
    final text = deleted
        ? '删除于 ${day(when)} · ${remainingDays(l, DateTime.now())} 天后永久删除'
        : '归档于 ${day(when)}';
    return panel(
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p['name'], style: bold),
          UiText(joinInfo([lotTitle(l), stock.organization(l), displayDate(l)]),
              style: small),
          UiText(text),
          UiText(
              deleted && l['archivedAt'] == 0
                  ? '删除前余量 ${amount(l["deletedQty"], units(p))}'
                  : kept > 0
                      ? '归档保留 ${amount(kept, units(p))}'
                      : '已用完 · 余量 0',
              style: small),
          Wrap(children: [
            TextButton(
                onPressed: () => act(() async {
                      if (deleted) {
                        await stock.restoreDeleted(l);
                        if (mounted) {
                          message(context,
                              l['archivedAt'] == 0 ? '已恢复到在用库存' : '已恢复到归档');
                        }
                      } else {
                        await recover(l);
                      }
                    }),
                child: UiText(!deleted && kept == 0 ? '补货恢复' : '恢复')),
            if (!deleted)
              TextButton(
                  onPressed: () => act(() async {
                        await moveToBin(context, [l]);
                      }),
                  child: const UiText('移入回收站'))
          ])
        ]),
        onTap: deleted ? null : () => go(context, Details(p['id'], l['id'])));
  }

  Widget list(List<Widget> children, String empty) => children.isEmpty
      ? Center(child: UiText(empty, style: small))
      : ListView(padding: const EdgeInsets.all(12), children: children);
  @override
  Widget build(BuildContext context) => DefaultTabController(
      length: 3,
      initialIndex: widget.initial,
      child: Scaffold(
          appBar: AppBar(
              title: const UiText('归档与回收站'),
              bottom: const TabBar(
                  labelColor: Colors.white,
                  unselectedLabelColor: Colors.white70,
                  indicatorColor: Colors.white,
                  tabs: [Tab(text: '已归档'), Tab(text: '回收站'), Tab(text: '置顶')])),
          body: ListenableBuilder(
              listenable: stock,
              builder: (c, _) {
                final removed = [...stock.recycled]..sort((a, b) =>
                    (b['deletedAt'] as int).compareTo(a['deletedAt']));
                return AbsorbPointer(
                    absorbing: busy,
                    child: TabBarView(children: [
                      Column(children: [
                        Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: field('搜索名称、批号或位置', query,
                                (v) => setState(() => query = v))),
                        strip([
                          for (final s in ['最近归档', '按到期日', '按名称'])
                            chip(s, s == order, () => setState(() => order = s))
                        ]),
                        Expanded(
                            child: list([
                          for (final l in stock.archived(order, search: query))
                            record(l, false)
                        ], '暂无匹配的归档记录'))
                      ]),
                      Column(children: [
                        Padding(
                            padding: const EdgeInsets.all(14),
                            child: UiText(
                                '${stock.spaceName} · 删除后保留 30 天，恢复时保留原归档状态。',
                                style: small)),
                        Expanded(
                            child: list(
                                [for (final l in removed) record(l, true)],
                                '回收站为空')),
                        if (removed.isNotEmpty)
                          SafeArea(
                              child: TextButton.icon(
                                  onPressed: () => act(clear),
                                  icon: const Icon(
                                      Icons.delete_forever_outlined,
                                      color: Colors.red),
                                  label: const UiText('清空回收站',
                                      style: TextStyle(color: Colors.red))))
                      ]),
                      list([
                        for (final p in stock.products.where((p) =>
                            p['pin'] == 1 && stock.batches(p['id']).isNotEmpty))
                          panel(ListTile(
                              title: Text(p['name']),
                              subtitle: UiText(amount(
                                  sumLots(stock.batches(p['id'])), units(p))),
                              trailing: TextButton(
                                  onPressed: () => act(() => stock.pin(p)),
                                  child: const UiText('取消置顶')),
                              onTap: () => go(context, Details(p['id'], null))))
                      ], '暂无置顶商品')
                    ]));
              })));
}
