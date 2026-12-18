part of 'main.dart';

class CsvPage extends StatefulWidget {
  final List<RowData> Function() current;
  const CsvPage(this.current, {super.key});
  @override
  State<CsvPage> createState() => _CsvState();
}

class _CsvState extends State<CsvPage> {
  CsvSheet? sheet;
  List<CsvLine>? lines;
  ImportReport? report;
  bool busy = false, skip = false, exporting = false;
  int? folder;
  String scope = '全部',
      label = '全部',
      filename = 'baozhiqi_${today().replaceAll("-", "")}.csv';
  Object? target;
  final fields = legacyFields.toSet();
  Future<void> run(Future<void> Function() task) async {
    if (busy) {
      return;
    }
    setState(() => busy = true);
    try {
      await attempt(context, task);
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> read() async {
    final raw = await device.invokeMethod<String>('readCsv');
    if (!mounted || raw == null) {
      return;
    }
    final f = CsvSheet(raw);
    sheet = f;
    lines = null;
    skip = false;
    folder = null;
    report = null;
    if (f.automatic && f.rows.length > (f.hasHeader ? 1 : 0)) {
      lines = f.preview(stock);
    }
  }

  Future<void> selectScope() async {
    final key = await choose<String>(context, '导出范围', {
      for (final k in ['全部', '当前筛选', '文件夹', '位置', '标签', '来源']) k: k
    });
    if (key == null || !mounted) {
      return;
    }
    Object? value;
    String title = key;
    if (key != '全部' && key != '当前筛选') {
      final options = <Object, String>{
        if (key == '来源')
          for (final l in stock.lots)
            l['source']: l['source'] == '' ? '未填写' : l['source']
        else
          ...paths(key)
      };
      if (options.isEmpty) {
        message(context, '暂无可选$key');
        return;
      }
      value = await choose<Object>(context, '选择$key', options);
      if (!mounted || value == null) {
        return;
      }
      title = '$key · ${options[value]}';
    }
    setState(() {
      scope = key;
      label = title;
      target = value;
    });
  }

  Future<void> write() async {
    final name = filename.trim();
    require(
        name.length > 4 &&
            name.length <= 120 &&
            name.toLowerCase().endsWith('.csv') &&
            !RegExp(r'[/\\:*?"<>|\x00-\x1f]').hasMatch(name),
        '请填写有效的 .csv 文件名');
    final rows = exportRows();
    final ok = await saveCsv(name, stockCsv(stock, rows, fields));
    if (mounted && ok) {
      message(context, '已导出 ${rows.length} 条记录，共 ${fields.length} 列');
    }
  }

  Future<void> apply() async {
    final rows = lines!;
    final valid =
        rows.where((e) => e.error == null && (!skip || !e.same)).length;
    if (valid != 0 &&
        !await confirm(
            context, '确认导入 $valid 条？', '将为每行新建商品和批次，保留原有记录。零库存归档，错误行跳过。',
            yes: '确认导入')) {
      return;
    }
    if (!mounted) {
      return;
    }
    await run(() async {
      report = await importCsv(stock, rows, skipSame: skip);
    });
  }

  Widget errors(Map<int, String> reasons) {
    final keys = reasons.keys.toList();
    return ExpansionTile(
        title: UiText('查看 ${reasons.length} 条失败原因'),
        children: [
          SizedBox(
              height: 200,
              child: ListView.builder(
                  primary: false,
                  itemCount: reasons.length,
                  itemBuilder: (_, i) {
                    final row = keys[i];
                    return ListTile(
                        title: UiText('第 $row 条 · ${reasons[row]}'));
                  }))
        ]);
  }

  List<Widget> preview(List<CsvLine> rows) {
    final same = rows.where((e) => e.same).length;
    final issues = {
      for (final r in rows)
        if (r.error != null) r.number: r.error!
    };
    return [
      heading('预览前 3 条 · 共 ${rows.length} 条'),
      for (final r in rows.take(3))
        panel(ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${ui("第 ${r.number} 条")} · ${r.p["name"]}',
                maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: UiText(
                r.error ??
                    '${decimal(r.l["qty"])} ${units(r.p).keys.first} · ${r.l["expiry"] == "" ? "无到期日" : displayDate(r.l)}',
                style: r.error == null
                    ? small
                    : const TextStyle(color: Colors.red)))),
      if (issues.isNotEmpty) errors(issues),
      ListTile(
          title: const UiText('统一放入文件夹'),
          subtitle:
              UiText(folder == null ? '沿用表中路径，未填放入默认文件夹' : stock.path(folder)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final id = await choose<int>(
                context, '文件夹归属', {0: '沿用表中路径', ...paths('文件夹')});
            if (id != null && mounted) {
              setState(() {
                folder = id == 0 ? null : id;
                lines = sheet!.preview(stock, folder: folder);
              });
            }
          }),
      if (same > 0)
        CheckboxListTile(
            title: UiText('已有 $same 条同名记录，跳过同名行'),
            value: skip,
            onChanged: (v) => setState(() => skip = v!)),
      const UiText('每行新建一个商品和批次。数量留空默认为 1，零数量归档。图片路径和状态仅供查看，临期日按本机规则计算。',
          style: small),
      TextButton(
          onPressed: () => setState(() => lines = null),
          child: const UiText('调整字段映射')),
      FilledButton(
          onPressed: apply,
          child: UiText(issues.length == rows.length ? '查看结果' : '开始导入'))
    ];
  }

  List<Widget> importing() {
    final f = sheet;
    if (report != null) {
      return [
        heading('导入结果'),
        UiText(report!.summary, style: bold),
        if (report!.errors.isNotEmpty) errors(report!.errors),
        OutlinedButton(
            onPressed: () => setState(() {
                  sheet = null;
                  lines = null;
                  report = null;
                }),
            child: const UiText('完成'))
      ];
    }
    if (f == null) {
      return [
        heading('从本机导入'),
        const UiText(
            '支持 UTF-8 和 GBK，包括旧版 11 列 CSV。请每次选择不超过 16 MB、1 万行的文件。选择文件后可预览，确认前不会写入。'),
        FilledButton.icon(
            onPressed: () => run(read),
            icon: const Icon(Icons.folder_open),
            label: const UiText('选择 CSV 文件'))
      ];
    }
    if (lines != null) {
      return preview(lines!);
    }
    return [
      heading('字段映射'),
      SwitchListTile(
          title: const UiText('第一行是表头'),
          value: f.hasHeader,
          onChanged: (v) => setState(() => f.reset(v))),
      const UiText('左侧为原列，点按选择对应字段。名称必选，同一字段只能映射一次。', style: small),
      for (int i = 0; i < f.mapping.length; i++)
        ListTile(
            title:
                Text(f.header[i], maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: UiText(f.mapping[i] == '' ? '忽略' : f.mapping[i]),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final k = await choose<String>(context, '对应字段', {
                '': '忽略',
                for (final k in csvFields)
                  k: referenceFields.contains(k) ? '$k（仅参考）' : k
              });
              if (mounted && k != null) {
                setState(() => f.mapping[i] = k);
              }
            }),
      FilledButton(
          onPressed: () => run(() async {
                lines = f.preview(stock, folder: folder);
              }),
          child: const UiText('预览记录')),
      TextButton(onPressed: () => run(read), child: const UiText('重新选择文件'))
    ];
  }

  List<RowData> exportRows() =>
      csvScope(stock, scope, scope == '当前筛选' ? widget.current() : const [],
          target: target);

  List<Widget> exportForm() => [
        ListTile(
            title: const UiText('导出范围'),
            subtitle: UiText('$label · ${exportRows().length} 条'),
            onTap: selectScope,
            trailing: const Icon(Icons.chevron_right)),
        field('文件名', filename, (v) => filename = v),
        const UiText(
            'CSV · UTF-8 BOM。每条库存或开封分份占一行。全部范围含归档，不含回收站。图片路径不包含原图。完整迁移请使用本机备份。',
            style: small),
        FilledButton(
            onPressed: () => run(write),
            child: UiText('导出 ${fields.length} 列')),
        Wrap(children: [
          for (final key in ['旧版 11 列', '全部字段', '仅名称'])
            TextButton(
                onPressed: () => setState(() {
                      fields
                        ..clear()
                        ..addAll(key == '全部字段'
                            ? csvFields
                            : key == '仅名称'
                                ? ['名称']
                                : legacyFields);
                    }),
                child: UiText(key))
        ]),
        for (final g in csvGroups.entries)
          ExpansionTile(
              title: UiText(g.key),
              subtitle: UiText('已选 ${g.value.where(fields.contains).length} 项'),
              children: [
                for (final k in g.value)
                  CheckboxListTile(
                      title: UiText(k),
                      value: fields.contains(k),
                      onChanged: k == '名称'
                          ? null
                          : (v) => setState(() {
                                if (v!) {
                                  fields.add(k);
                                } else {
                                  fields.remove(k);
                                }
                              }))
              ])
      ];
  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: Scaffold(
          appBar: AppBar(title: const UiText('CSV 导入导出')),
          body: SafeArea(
              child: AbsorbPointer(
                  absorbing: busy,
                  child: ListView(
                      key: ValueKey(exporting
                          ? 'export'
                          : report != null
                              ? 'result'
                              : lines != null
                                  ? 'preview'
                                  : sheet == null
                                      ? 'select'
                                      : 'map'),
                      padding: const EdgeInsets.all(16),
                      children: [
                        SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(value: false, label: UiText('导入')),
                              ButtonSegment(value: true, label: UiText('导出'))
                            ],
                            selected: {
                              exporting
                            },
                            onSelectionChanged: (v) =>
                                setState(() => exporting = v.single)),
                        if (busy) const LinearProgressIndicator(),
                        if (exporting) ...exportForm() else ...importing()
                      ])))));
}
