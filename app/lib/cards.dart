part of 'main.dart';

class CardSettings extends StatelessWidget {
  const CardSettings({super.key, this.priority = false});
  final bool priority;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (context, _) {
        final mode = stock.cardMode;
        final fields = priority ? stock.priority : stock.fieldsFor(mode);
        Future<void> update(RowData map) =>
            stock.saveSetting('cards', {...stock.cardPrefs, ...map});
        void save() => attempt(
            context,
            () => priority
                ? stock.saveSetting('priority', fields)
                : update({mode: fields}));
        return Scaffold(
            appBar:
                AppBar(title: UiText(priority ? '已开封扣减顺序' : '商品卡片'), actions: [
              whiteAction(
                  '恢复默认',
                  () => attempt(
                      context,
                      () => priority
                          ? stock.saveSetting('priority', priorities)
                          : stock.saveSetting('cards', {})))
            ]),
            body: ListView(padding: const EdgeInsets.all(16), children: [
              if (priority)
                const UiText('优先消耗已开封库存。长按拖动排序，同一条件相同时比较下一项。未开封库存按实际到期时间排序。',
                    style: small)
              else
                for (final e in cardOptions.entries)
                  pick<String>(
                      e.key,
                      stock.cardPrefs[e.key] ?? e.value.first,
                      {for (final k in e.value) k: k},
                      (v) => attempt(context, () => update({e.key: v}))),
              heading('长按拖动排序'),
              ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: fields.length,
                  onReorder: (a, b) {
                    fields.insert(b > a ? b - 1 : b, fields.removeAt(a));
                    save();
                  },
                  itemBuilder: (c, i) => ReorderableDelayedDragStartListener(
                      index: i,
                      key: ValueKey(fields[i]),
                      child: ListTile(
                          leading: const Icon(Icons.drag_handle),
                          title: UiText(fields[i]),
                          trailing: priority || fields[i] == '名称'
                              ? null
                              : IconButton(
                                  tooltip: ui('隐藏${fields[i]}'),
                                  icon: const Icon(Icons.visibility_outlined),
                                  onPressed: () {
                                    fields.removeAt(i);
                                    save();
                                  })))),
              if (!priority)
                Wrap(spacing: 6, children: [
                  for (final name
                      in cardFields.where((f) => !fields.contains(f)))
                    ActionChip(
                        label: UiText('＋ $name'),
                        onPressed: () {
                          fields.add(name);
                          save();
                        })
                ]),
            ]));
      });
}

Widget cardInfo(
    BuildContext context, CardData data, String name, List<String> fields,
    {required bool child, required bool gallery}) {
  final nearest = data.nearest;
  final expired = data.expired;
  final multi = data.count > 1;
  final cover = photos(data.p);
  final progress = data.fraction;
  final opts = data.options;
  final dark = Theme.of(context).brightness == Brightness.dark;
  final palette = dark
      ? const {
          '正常': Color(0xff91d996),
          '临期': Color(0xffffb969),
          '已过期': Color(0xffff958d),
          '无到期日': Color(0xffbac5d6),
          '已归档': Color(0xffb6c1ce)
        }
      : colors;
  final shade = palette['已过期']!;
  final state =
      stateOf(nearest ?? data.rows.first, data.now, time: data.minute);
  final badges = <Widget>[
    if (expired.isNotEmpty)
      UiText('已过期 ${batchCount(expired)} 批',
          style: TextStyle(
              color: shade,
              fontWeight: opts['混合状态'] == '未过期优先'
                  ? FontWeight.normal
                  : FontWeight.bold)),
    if (data.countdown != '')
      UiText(data.countdown,
          style: TextStyle(
              color: expired.isEmpty ? palette[state] : palette['临期'],
              fontWeight: opts['混合状态'] == '过期优先'
                  ? FontWeight.normal
                  : FontWeight.bold)),
    if (multi) UiText('共 ${data.count} 批', style: small)
  ];
  final tags = data.rows.map(stock.organization).where((s) => s != '').toSet();
  final shown = child ? ['名称', '剩余时间', '数量', '到期日期', '开封状态', '标签'] : fields;
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    for (final field in shown)
      switch (field) {
        '图片' => cover.isEmpty
            ? Container(
                height: gallery ? 86 : 34,
                alignment: Alignment.centerLeft,
                child: const Icon(Icons.inventory_2_outlined, color: muted))
            : Align(
                alignment: Alignment.centerLeft,
                child: photo(cover.first, size: gallery ? 92 : 48)),
        '名称' =>
          Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: bold),
        '剩余时间' => Wrap(spacing: 6, children: badges),
        '数量' => UiText(data.quantities,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        '开封状态' when data.breakdown != '' =>
          UiText(data.breakdown, style: small),
        '到期日期' when nearest != null && nearest['expiry'] != '' =>
          UiText('到期 ${displayDate(nearest)}', style: small),
        '标签' when tags.isNotEmpty => Text(tags.join(' · '), style: small),
        '进度条' when progress != null => Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              if (opts['进度条'] != '隐藏')
                Expanded(
                    child: LinearProgressIndicator(
                        value: progress,
                        minHeight: opts['进度条'] == '粗条' ? 8 : 3,
                        color: palette[state],
                        backgroundColor: dark ? Colors.white24 : paper)),
              if (opts['剩余比例'] == '显示')
                UiText('  剩 ${(progress * 100).floor()}%', style: small)
            ])),
        _ => const SizedBox.shrink()
      }
  ]);
}
