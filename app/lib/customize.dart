part of 'main.dart';

class LayoutEditor extends StatefulWidget {
  final String name;
  final String? category;
  const LayoutEditor(this.name, {this.category, super.key});
  @override
  State<LayoutEditor> createState() => _LayoutState();
}

class _LayoutState extends State<LayoutEditor> {
  String get name => widget.name;
  bool get template => widget.category != null;
  bool get unitList => name == '常用单位';
  late List<String> chosen = template
      ? stock.entryFields(widget.category!)
      : unitList
          ? stock.favoriteUnits
          : stock.layout(name);
  List<String> get choices => template
      ? allFields
      : unitList
          ? commonUnits
          : name == '快捷菜单'
              ? [...entryActions, ...moreActions]
              : layoutDefaults[name]!;
  bool fixed(String k) =>
      name == '底部导航' ||
      (template && ['名称', '数量', '单位', '生产日期', '保质期'].contains(k));
  Future<void> save() async {
    final ok = await attempt(
        context,
        () => template
            ? stock.saveTemplate(widget.category!, chosen)
            : stock.saveSetting(name, chosen));
    if (mounted && ok) Navigator.pop(context, true);
  }

  void reset() => setState(() => chosen = List<String>.of(template
      ? coreFields
      : unitList
          ? commonUnits
          : layoutDefaults[name]!));
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: UiText(name), actions: [whiteAction('保存', save)]),
      body: ReorderableListView.builder(
          padding: const EdgeInsets.all(12),
          buildDefaultDragHandles: false,
          header:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            UiText(
                unitList
                    ? '首项作为新商品基础单位，已有商品不变。'
                    : template
                        ? '拖动调整顺序。隐藏选填项会保留原始数据。'
                        : '拖动右侧手柄调整顺序，仅影响该菜单。',
                style: small),
            TextButton(onPressed: reset, child: const UiText('恢复默认')),
          ]),
          itemCount: chosen.length,
          onReorder: (from, to) => setState(() {
                final v = chosen.removeAt(from);
                chosen.insert(to > from ? to - 1 : to, v);
              }),
          itemBuilder: (c, i) {
            final k = chosen[i];
            return ListTile(
                key: ValueKey(k),
                title: UiText(k),
                leading: fixed(k)
                    ? const Icon(Icons.lock_outline, size: 18)
                    : IconButton(
                        tooltip: ui('移除$k'),
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => setState(() => chosen.removeAt(i))),
                trailing: ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                        padding: EdgeInsets.all(10),
                        child: Icon(Icons.drag_handle))));
          },
          footer:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (choices.any((k) => !chosen.contains(k))) heading('可添加'),
            Wrap(spacing: 6, children: [
              for (final k in choices.where((k) => !chosen.contains(k)))
                ActionChip(
                    label: UiText(k),
                    avatar: const Icon(Icons.add, size: 15),
                    onPressed: () => setState(() => chosen.add(k)))
            ]),
            if (unitList)
              TextButton.icon(
                  icon: const Icon(Icons.add),
                  label: const UiText('自定义单位'),
                  onPressed: () async {
                    final s = (await ask(context, '新单位'))?.trim();
                    if (mounted &&
                        s != null &&
                        s.isNotEmpty &&
                        !chosen.contains(s)) setState(() => chosen.add(s));
                  })
          ])));
}

class PreferencesPage extends StatelessWidget {
  const PreferencesPage({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (c, _) {
        Widget sort(String key) => ListTile(
            title: UiText(key),
            subtitle: UiText(
                (key == '常用单位' ? stock.favoriteUnits : stock.layout(key))
                    .join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(c, LayoutEditor(key)));
        Widget option(String k) => ListTile(
            title: UiText(k),
            subtitle: UiText(stock.option(k)),
            trailing: const Icon(Icons.unfold_more),
            onTap: () async {
              final v =
                  await choose(c, k, {for (final v in optionLists[k]!) v: v});
              if (v != null && c.mounted) {
                await attempt(c, () => stock.saveSetting(k, v));
              }
            });
        Future<void> edit(String category) async {
          await go(
              c,
              LayoutEditor(category.isEmpty ? '通用模板' : category,
                  category: category));
        }

        final templates = stock.templatesByCategory;
        return Scaffold(
            appBar: AppBar(title: const UiText('录入与个性化')),
            body: ListView(padding: const EdgeInsets.all(12), children: [
              heading('首页与快捷操作'),
              panel(Column(children: [
                sort('底部导航'),
                sort('侧栏清单'),
                sort('快捷菜单'),
                option('单击＋'),
                option('长按＋'),
                TextButton(
                    onPressed: () => attempt(c, () => stock.resetGestures()),
                    child: const UiText('恢复默认手势'))
              ])),
              heading('外观'),
              panel(Column(children: [
                option('语言'),
                option('显示模式'),
                option('主题色'),
                option('字号'),
                if (Platform.isAndroid || Platform.isIOS) const LauncherTile()
              ])),
              heading('字段与分类模板'),
              panel(Column(children: [
                for (final category in {
                  '',
                  '食品',
                  '药品',
                  '化妆品',
                  ...templates.keys,
                  ...stock.products.map((p) => p['category'] as String)
                })
                  ListTile(
                      title: UiText(category.isEmpty ? '通用模板' : category),
                      subtitle: UiText(templates.containsKey(category)
                          ? '自定义 · ${templates[category]!.length} 项'
                          : category == ''
                              ? '默认七项'
                              : '沿用通用模板'),
                      onTap: () => edit(category),
                      trailing: templates.containsKey(category)
                          ? IconButton(
                              tooltip: ui('取消自定义'),
                              icon: const Icon(Icons.restore),
                              onPressed: () async {
                                if (await confirm(
                                        c, '取消自定义模板？', '保留商品和已录入数据。') &&
                                    c.mounted) {
                                  await attempt(c,
                                      () => stock.saveTemplate(category, null));
                                }
                              })
                          : const Icon(Icons.chevron_right)),
                TextButton(
                    onPressed: () async {
                      final s = (await ask(c, '分类名称'))?.trim();
                      if (s != null && s.isNotEmpty && c.mounted) await edit(s);
                    },
                    child: const UiText('新增分类模板'))
              ])),
              heading('录入设置'),
              panel(Column(children: [
                for (final k in ['默认生产日', '默认期限单位', '期限模式', '保存后', '扫码名称'])
                  option(k),
                sort('日期快捷选项'),
                sort('常用单位'),
                for (final k in switches)
                  SwitchListTile(
                      title: UiText(k),
                      value: stock.enabled(k),
                      onChanged: (v) =>
                          attempt(c, () => stock.saveSetting(k, v)))
              ]))
            ]));
      });
}

class MaintenancePage extends StatefulWidget {
  const MaintenancePage({super.key});
  @override
  State<MaintenancePage> createState() => _MaintenanceState();
}

class _MaintenanceState extends State<MaintenancePage> {
  bool busy = false;
  Future<void> run(bool clear) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await attempt(context, () async {
        if (clear) {
          final n = await device.invokeMethod<int>('clearCache');
          PaintingBinding.instance.imageCache.clear();
          if (mounted) message(context, '已释放图片缓存，清理 ${n ?? 0} 个临时文件');
        } else {
          await stock.rebuildSearch();
          if (mounted) message(context, '已重建索引并通过数据库完整性检查');
        }
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const UiText('本机数据维护')),
      body: ListView(children: [
        ListTile(
            title: const UiText('清理缓存'),
            subtitle: const UiText('释放内存图片和临时拍摄、导出副本。保留商品图片与已保存文件。'),
            enabled: !busy,
            onTap: () => run(true)),
        ListTile(
            title: const UiText('重建搜索索引'),
            subtitle: const UiText('刷新商品、条码、供应商、批次与活动检索，不更改库存或流水。'),
            enabled: !busy,
            onTap: () => run(false)),
        if (busy) const LinearProgressIndicator()
      ]));
}
