part of 'main.dart';

Future<String?> ask(BuildContext context, String title,
        {String value = '', bool numeric = false}) =>
    showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
                title: UiText(title),
                content: TextFormField(
                    initialValue: value,
                    autofocus: true,
                    keyboardType: numeric ? number : null,
                    onChanged: (v) => value = v,
                    onFieldSubmitted: (v) => Navigator.pop(c, v.trim())),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const UiText('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, value.trim()),
                      child: const UiText('确定'))
                ]));

Map<int, String> paths(String kind) =>
    {for (final n in stock.tree(kind)) n['id']: stock.path(n['id'])};
Map<int, String> get ruleOptions =>
    {0: '跟随默认', for (final r in stock.rules.values) r.id: r.name};
const orgKeys = {'文件夹': 'folder', '位置': 'location', '标签': 'tags'};
Widget togglePref(BuildContext c, String title, String key, {String? detail}) =>
    SwitchListTile(
        title: UiText(title),
        subtitle: detail == null ? null : UiText(detail, style: small),
        value: stock.prefs[key] == 1,
        onChanged: (v) => attempt(c, () => stock.preference(key, v ? 1 : 0)));
Widget chooseTags(String title, List<int> tags, ValueChanged<List<int>> set) =>
    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(title),
      Wrap(spacing: 6, children: [
        for (final e in paths('标签').entries)
          chip(
              e.value,
              tags.contains(e.key),
              () => set(tags.contains(e.key)
                  ? ([...tags]..remove(e.key))
                  : [...tags, e.key]))
      ])
    ]);

class Manage extends StatelessWidget {
  final String kind;
  const Manage(this.kind, {super.key});
  Future<void> edit(BuildContext c, [RowData? n]) async {
    if (kind == '空间') {
      final name =
          await ask(c, n == null ? '新增空间' : '空间改名', value: n?['name'] ?? '');
      if (name != null && c.mounted) {
        await attempt(c, () => stock.saveSpace(name, id: n?['id']));
      }
    } else {
      await go(c, NodeEditor(kind, n));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (c, _) {
        final spaces = kind == '空间',
            rows = spaces ? stock.spaces : stock.tree(kind);
        return Scaffold(
            appBar: AppBar(
                title: UiText('$kind管理'),
                actions: [whiteAction('新增', () => edit(c))]),
            body: ListView(padding: const EdgeInsets.all(12), children: [
              UiText(
                  spaces
                      ? '轻触切换空间。商品档案共用，库存与盘点分别记录。'
                      : '${stock.spaceName} · 最多 ${depths[kind]} 层 · 轻触编辑或移动',
                  style: small),
              const SizedBox(height: 12),
              if (rows.isEmpty)
                FilledButton.tonal(
                    onPressed: () => edit(c), child: UiText('新建$kind')),
              for (final n in rows)
                panel(ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                        spaces ? Icons.home_work_outlined : Icons.circle,
                        color: spaces ? green : Color(n['color']),
                        size: 20),
                    title: Text(spaces ? n['name'] : stock.path(n['id'])),
                    subtitle: UiText(
                        spaces
                            ? (stock.space == n['id'] ? '当前空间' : '切换到此空间')
                            : joinInfo([
                                if (stock.defaultFolder == n['id']) '默认',
                                stock.counts({
                                  orgKeys[kind]!: [n['id']]
                                })
                              ]),
                        style: small),
                    trailing: spaces
                        ? IconButton(
                            tooltip: ui('改名'),
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => edit(c, n))
                        : PopupMenuButton<String>(
                            onSelected: (v) => attempt(c, () async {
                                  final id = n['id'] as int;
                                  if (v == '设为默认') {
                                    await stock.preference(
                                        'defaultFolder${stock.space}', id);
                                  } else if (v == '删除') {
                                    final info = kind == '文件夹'
                                        ? '直属批次和子文件夹将移入默认文件夹。'
                                        : kind == '位置'
                                            ? '移除位置关联，子项移到上一级。'
                                            : '移除标签关联，子项移到上一级。';
                                    if (await confirm(c, '删除「${n["name"]}」？',
                                        '$info 库存数量不变。相关清单可能需要重新选择条件。',
                                        yes: '删除')) await stock.removeNode(id);
                                  } else {
                                    final ids = rows
                                        .where(
                                            (r) => r['parent'] == n['parent'])
                                        .map((r) => r['id'] as int)
                                        .toList();
                                    final i = ids.indexOf(id),
                                        j = i + (v == '上移' ? -1 : 1);
                                    require(
                                        j >= 0 && j < ids.length, '已经在最前或最后');
                                    ids.insert(j, ids.removeAt(i));
                                    await stock.reorderNodes(ids);
                                  }
                                }),
                            itemBuilder: (_) => [
                                  for (final s in [
                                    '上移',
                                    '下移',
                                    if (kind == '文件夹' &&
                                        n['parent'] == 0 &&
                                        stock.defaultFolder != n['id'])
                                      '设为默认',
                                    if (stock.defaultFolder != n['id']) '删除'
                                  ])
                                    PopupMenuItem(value: s, child: UiText(s))
                                ]),
                    onTap: () async {
                      if (!spaces) {
                        await edit(c, n);
                        return;
                      }
                      if (await attempt(c,
                              () => stock.preference('activeSpace', n['id'])) &&
                          c.mounted) Navigator.pop(c, true);
                    }))
            ]));
      });
}

class NodeEditor extends StatefulWidget {
  final String kind;
  final RowData? item;
  const NodeEditor(this.kind, this.item, {super.key});
  @override
  State<NodeEditor> createState() => _NodeEditorState();
}

class _NodeEditorState extends State<NodeEditor> {
  late final n = widget.item, kind = widget.kind;
  late String name = n?['name'] ?? '';
  late int parent = n?['parent'] ?? 0,
      rule = n?['rule'] ?? 0,
      location = n?['location'] ?? 0,
      color = n?['color'] ?? 0xff2e7d32;
  late List<int> tags = tagsOf(n ?? {});
  @override
  Widget build(BuildContext c) => Scaffold(
      appBar:
          AppBar(title: UiText('${n == null ? "新增" : "编辑"}$kind'), actions: [
        whiteAction('保存', () async {
          if (await attempt(
                  c,
                  () => stock.saveNode(kind, name,
                      id: n?['id'],
                      parent: parent,
                      rule: rule,
                      location: location,
                      tags: tags,
                      color: color)) &&
              c.mounted) Navigator.pop(c);
        })
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        field('$kind名称', name, (v) => name = v),
        if (n?['id'] != stock.defaultFolder)
          pick<int>(
              '上级$kind',
              parent,
              {
                0: '顶层',
                for (final e in paths(kind).entries)
                  if (!stock.ancestors(e.key).contains(n?['id'])) e.key: e.value
              },
              (v) => setState(() => parent = v)),
        heading('标记颜色'),
        Wrap(spacing: 6, children: [
          for (final v in [
            0xff2e7d32,
            0xff1976d2,
            0xffed7400,
            0xffc62828,
            0xff8354ad,
            0xff607d8b
          ])
            IconButton(
                icon: Icon(v == color ? Icons.check_circle : Icons.circle,
                    color: Color(v)),
                onPressed: () => setState(() => color = v))
        ]),
        if (kind == '文件夹') ...[
          pick('临期规则', rule, ruleOptions, (v) => setState(() => rule = v)),
          pick<int>('新批次默认位置', location, {0: '未设置', ...paths('位置')},
              (v) => setState(() => location = v)),
          if (paths('标签').isNotEmpty)
            chooseTags('新批次默认标签', tags, (v) => setState(() => tags = v))
        ]
      ]));
}

Future<String?> calendarDay(BuildContext c, String current) async {
  final d = await showDatePicker(
      context: c,
      initialDate: current.isEmpty ? DateTime.now() : date(current),
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31));
  return d == null ? null : day(d);
}

Widget dateButton(
        BuildContext c, String label, String value, ValueChanged<String> set) =>
    TextButton(
        onPressed: () async {
          final d = await calendarDay(c, value);
          if (d != null && c.mounted) set(d);
        },
        child: UiText(value.isEmpty ? label : value));

class Filters extends StatefulWidget {
  final RowData initial;
  final RowData? list;
  const Filters(this.initial, {this.list, super.key});
  @override
  State<Filters> createState() => _FiltersState();
}

class _FiltersState extends State<Filters> {
  late RowData f = {...widget.initial};
  int revision = 0;
  void put(String k, dynamic v) => setState(() {
        if (v == false || v == '' || v is List && v.isEmpty) {
          f.remove(k);
        } else {
          f[k] = v;
        }
      });
  Widget choices(String title, String key, Map<dynamic, String> options) {
    final selected = List.of(f[key] ?? []);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(title),
      Wrap(spacing: 5, children: [
        for (final e in options.entries)
          chip(e.value, selected.contains(e.key), () {
            final values = [...selected];
            if (!values.remove(e.key)) values.add(e.key);
            put(key, values);
          })
      ])
    ]);
  }

  Future<void> done(bool save) async {
    for (final k in ['expiry', 'bought']) {
      final a = f['${k}From'] as String?, b = f['${k}To'] as String?;
      if (a != null && b != null && a.compareTo(b) > 0) {
        message(context, '开始日期不能晚于结束日期');
        return;
      }
    }
    if (save) {
      final name =
          await ask(context, '智能清单名称', value: widget.list?['name'] ?? '');
      if (name == null || !mounted) return;
      if (!await attempt(
          context, () => stock.saveList(name, f, id: widget.list?['id']))) {
        return;
      }
    }
    if (mounted) Navigator.pop(context, f);
  }

  @override
  Widget build(BuildContext c) => Scaffold(
      appBar: AppBar(title: UiText(widget.list?['name'] ?? '高级筛选'), actions: [
        whiteAction(
            '重置',
            () => setState(() {
                  f = {};
                  revision++;
                }))
      ]),
      body: ListView(
          key: ValueKey(revision),
          padding: const EdgeInsets.all(16),
          children: [
            const UiText('同组内匹配任一条件，不同组同时满足。默认含子项，仅显示在用库存。', style: small),
            for (final e in {
              'word': '关键词',
              'source': '购买渠道',
              'brand': '品牌（精确）',
              'supplier': '供应商（精确）',
              'channel': '来源（精确）',
              'category': '商品分类（精确）'
            }.entries)
              field(e.value, f[e.key] ?? '', (v) => put(e.key, v.trim())),
            choices('状态', 'state', {for (final s in colors.keys) s: s}),
            for (final e in orgKeys.entries)
              if (paths(e.key).isNotEmpty)
                choices(e.key, e.value, paths(e.key)),
            for (final e in {
              'opened': '仅已开封',
              'pin': '仅置顶',
              'safe': '已设安全库存',
              'direct': '不含子文件夹及子位置',
              'archived': '包含归档'
            }.entries)
              CheckboxListTile(
                  title: UiText(e.value),
                  value: f[e.key] == true,
                  onChanged: (v) => put(e.key, v)),
            for (final e in {'expiry': '到期日', 'bought': '购买日'}.entries) ...[
              heading(e.value),
              Row(children: [
                for (final k in ['From', 'To'])
                  Expanded(
                      child: dateButton(c, k == 'From' ? '起始日期' : '截止日期',
                          f[e.key + k] ?? '', (v) => put(e.key + k, v))),
                IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      put('${e.key}From', '');
                      put('${e.key}To', '');
                    })
              ])
            ],
          ]),
      bottomNavigationBar: SafeArea(
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: pair(
                  OutlinedButton(
                      onPressed: () => done(true),
                      child: UiText(widget.list == null ? '存为智能清单' : '更新清单')),
                  FilledButton(
                      onPressed: () => done(false),
                      child:
                          UiText('查看 ${batchCount(stock.filtered(f))} 批'))))));
}
