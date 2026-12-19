part of 'main.dart';

class SettingsPage extends StatefulWidget {
  final List<RowData> Function()? current;
  const SettingsPage({super.key, this.current});
  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> with WidgetsBindingObserver {
  Map<String, dynamic> cfg = {
    'hour': 9,
    'minute': 0,
    'enabled': false,
    'allowed': false
  };
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  Future<void> load() async {
    final m = await device.invokeMapMethod<String, dynamic>('settings');
    if (mounted && m != null) setState(() => cfg = m);
  }

  bool processing = false;
  Future<void> backup(bool restoring) async {
    if (processing) return;
    setState(() => processing = true);
    try {
      await attempt(context, () async {
        final paths = (await device.invokeListMethod<String>('backupPaths'))!;
        final images = Directory(paths.first);
        final file = File(paths.last);
        BackupPlan? plan;
        try {
          if (restoring) {
            if (await device.invokeMethod<bool>('readBackup') != true) return;
            plan = await BackupPlan.inspect(stock, images, file);
            if (!mounted ||
                !await confirm(context, '覆盖本机全部空间？',
                    '${plan.summary}\n将替换现有库存、图片、流水、规则与应用偏好。请先备份当前数据。此操作无法撤销。',
                    yes: '确认恢复')) return;
            await plan.restore(stock, images);
            if (mounted) {
              Navigator.popUntil(context, (route) => route.isFirst);
              message(context, '已恢复 · ${plan.summary}');
            }
          } else {
            await exportBackup(stock, images, file);
            await BackupPlan.verify(stock, file);
            if (await device.invokeMethod<bool>('writeBackup') == true &&
                mounted) message(context, '完整备份已保存');
          }
        } finally {
          await plan?.discard();
          if (await file.exists()) await file.delete();
        }
      });
    } finally {
      if (mounted) setState(() => processing = false);
    }
  }

  Future<bool> allow() async {
    final ok = await device.invokeMethod<bool>('permission') ?? false;
    await load();
    if (!ok && mounted) message(context, '未获通知权限，请打开系统通知设置');
    return ok;
  }

  Future<void> update(Map<String, dynamic> change) async {
    await device.invokeMethod('schedule', {...cfg, ...change});
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay(hour: cfg['hour'], minute: cfg['minute']);
    return ListView(padding: const EdgeInsets.all(12), children: [
      heading('临期判定'),
      panel(
          ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.rule, color: green),
              title: const UiText('临期规则'),
              subtitle: UiText('默认 · ${stock.rules[stock.defaultId]!.name}'),
              trailing: const Icon(Icons.chevron_right)),
          onTap: () => go(context, const RulesPage())),
      panel(ListTile(
          leading: const Icon(Icons.restore_from_trash_outlined, color: green),
          title: const UiText('归档与回收站'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => go(context, const ArchivePage()))),
      heading('本机备份'),
      panel(ListTile(
          leading: const Icon(Icons.table_chart_outlined, color: green),
          title: const UiText('CSV 导入导出'),
          subtitle: const UiText('表格预览、字段映射和按范围导出'),
          onTap: processing
              ? null
              : () =>
                  go(context, CsvPage(widget.current ?? () => stock.lots)))),
      panel(Column(children: [
        ListTile(
            leading: const Icon(Icons.save_alt, color: green),
            title: const UiText('完整备份'),
            subtitle:
                const UiText('含所有空间、图片、流水与应用偏好。文件未加密，请妥善保管。', style: small),
            onTap: processing ? null : () => backup(false)),
        ListTile(
            leading: const Icon(Icons.restore, color: green),
            title: const UiText('从备份恢复'),
            subtitle: const UiText('选择本机 .bzq 文件，校验通过后再确认覆盖。', style: small),
            onTap: processing ? null : () => backup(true)),
        ListTile(
            leading: const Icon(Icons.schedule, color: green),
            title: const UiText('定期备份'),
            subtitle: UiText(
                Platform.isIOS ? '到期后首次打开应用时备份' : '每天或每周 · 仅保存到选定的本机目录',
                style: small),
            onTap: processing ? null : () => go(context, const PeriodicPage())),
        if (processing) const LinearProgressIndicator()
      ])),
      heading('本地提醒'),
      panel(Column(children: [
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const UiText('每日库存提醒'),
            subtitle: UiText(Platform.isIOS ? '每天提醒查看库存' : '汇总临期和已过期的在用批次',
                style: small),
            value: cfg['enabled'],
            onChanged: (v) => attempt(context, () async {
                  if (!v || await allow()) await update({'enabled': v});
                })),
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: const UiText('提醒时间'),
            trailing: UiText(time.format(context), style: bold),
            onTap: () async {
              final t =
                  await showTimePicker(context: context, initialTime: time);
              if (t != null && context.mounted) {
                await attempt(context,
                    () => update({'hour': t.hour, 'minute': t.minute}));
              }
            }),
        if (!cfg['allowed'])
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: const UiText('系统通知未开启'),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => device.invokeMethod('system')),
        OutlinedButton.icon(
            onPressed: () => attempt(context, () async {
                  if (await allow()) await device.invokeMethod('test');
                }),
            icon: const Icon(Icons.notifications_none),
            label: const UiText('发送测试通知')),
        const UiText('通知只在本机生成，受系统省电策略影响可能延迟。', style: small)
      ])),
      heading('库存设置'),
      panel(Column(children: [
        ListTile(
            leading: const Icon(Icons.dashboard_customize_outlined),
            title: const UiText('录入与个性化'),
            subtitle: const UiText('模板、底部导航、快捷操作及外观'),
            onTap: () => go(context, const PreferencesPage())),
        if (Platform.isIOS)
          ListTile(
              leading: const Icon(Icons.widgets_outlined),
              title: const UiText('桌面组件'),
              subtitle: const UiText('今日库存显示范围'),
              onTap: () => go(context, const WidgetRangePage())),
        if (Platform.isAndroid)
          ListTile(
              leading: const Icon(Icons.widgets_outlined),
              title: const UiText('桌面组件'),
              subtitle: const UiText('预览、添加今日库存与库存概览'),
              onTap: () => attempt(
                  context,
                  () => device.invokeMethod<void>(
                      'widgets', {'lang': stock.option('语言')}))),
        ListTile(
            leading: const Icon(Icons.build_outlined),
            title: const UiText('本机数据维护'),
            onTap: () => go(context, const MaintenancePage()))
      ])),
      panel(Column(children: [
        ListTile(
            title: const UiText('常用币种'),
            subtitle: UiText(stock.preferredCurrencies.join(' · ')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final codes = stock.preferredCurrencies;
              final save = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => StatefulBuilder(
                      builder: (ctx, change) => AlertDialog(
                              title: const UiText('常用币种'),
                              content: SingleChildScrollView(
                                  child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    UiText(
                                        '新记录默认 ${codes.first}。按选择顺序排列，已有价格保持原币种。'),
                                    Wrap(spacing: 6, children: [
                                      for (final code in currencies)
                                        FilterChip(
                                            label: UiText(code),
                                            selected: codes.contains(code),
                                            onSelected: codes.length == 1 &&
                                                    codes.contains(code)
                                                ? null
                                                : (on) => change(() {
                                                      if (on) {
                                                        codes.add(code);
                                                      } else {
                                                        codes.remove(code);
                                                      }
                                                    }))
                                    ])
                                  ])),
                              actions: [
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const UiText('取消')),
                                FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const UiText('保存'))
                              ])));
              if (save == true && context.mounted) {
                await attempt(context, () async {
                  await stock.setCurrencies(codes);
                  if (mounted) setState(() {});
                });
              }
            }),
        for (final label in ['商品卡片', '已开封扣减顺序'])
          ListTile(
              title: UiText(label),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => go(context, CardSettings(priority: label != '商品卡片')))
      ])),
      panel(Column(children: [
        togglePref(context, '保质期含生产当天', 'inclusive',
            detail: '仅用于新批次的自动到期日，开封期限单独计算。'),
        togglePref(context, '所有空间合并判断安全库存', 'combined',
            detail: '合并时只用商品默认上下限，保留空间自定义值。'),
        togglePref(context, '补货判断计入已过期库存', 'includeExpired',
            detail: '不影响自动消耗可用范围。'),
        togglePref(context, '长按卡片直接多选', 'multiLong'),
        ListTile(
            title: const UiText('卡片快捷操作'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(context, const ShortcutsPage())),
        for (final k in ['空间', ...depths.keys])
          ListTile(
              title: UiText('$k管理'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => go(context, Manage(k))),
      ])),
      heading('关于'),
      if (cfg['imageCount'] != null)
        UiText('本机商品图片  ${cfg['imageCount']} 张', style: small),
      UiText('保质期管家  ${cfg['version'] ?? ''}\n数据和图片仅保存在这台设备。卸载或清除应用数据会删除所有记录。',
          style: small)
    ]);
  }
}

class RulesPage extends StatelessWidget {
  const RulesPage({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (context, _) {
        final list = stock.rules.values.toList();
        final active = stock.rules[stock.defaultId]!;
        Widget entry(Rule r) => panel(
            Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(r.name, style: bold),
                    UiText(r.description, style: small)
                  ])),
              if (r == active) pill('默认', green),
              PopupMenuButton<String>(
                  itemBuilder: (c) => [
                        for (final v in [
                          '编辑',
                          '复制',
                          if (r != active) '设为默认',
                          if (!r.builtin && r != active) '删除'
                        ])
                          PopupMenuItem(value: v, child: UiText(v))
                      ],
                  onSelected: (s) async {
                    if (s == '编辑' || s == '复制') {
                      go(
                          context,
                          RuleEditor(s == '复制'
                              ? Rule(0, '${r.name} 副本', r.fixed, r.bands)
                              : r));
                      return;
                    }
                    if (s == '删除') {
                      if (await confirm(
                              context, '删除规则？', '使用此规则的批次将改用全局默认规则。') &&
                          context.mounted) {
                        await attempt(context, () => stock.deleteRule(r));
                      }
                    } else {
                      final n = stock.lots.where((b) => b['rule'] == 0).length;
                      if (await confirm(
                              context, '设为默认规则？', '将重新计算 $n 条批次的临期日。') &&
                          context.mounted) {
                        await attempt(context,
                            () => stock.preference('defaultRule', r.id));
                      }
                    }
                  })
            ]),
            accent: r == active ? green : const Color(0xffdce4dc),
            onTap: () => go(context, RuleEditor(r)));
        return Scaffold(
            appBar: AppBar(title: const UiText('临期规则'), actions: [
              whiteAction(
                  '＋ 添加', () => go(context, const RuleEditor(Rule(0, '', 7))))
            ]),
            body: ListView(padding: const EdgeInsets.all(12), children: [
              heading('默认规则'),
              entry(active),
              heading('其他规则'),
              for (final r in list.where((r) => r != active)) entry(r),
              const UiText('单个批次的指定规则优先。缺少生产日期或未命中区间时，按固定天数兜底。到期当天仍算临期。',
                  style: small)
            ]));
      });
}

class RuleEditor extends StatefulWidget {
  final Rule initial;
  const RuleEditor(this.initial, {super.key});
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final id = widget.initial.id;
  late String name = widget.initial.name;
  late bool dynamicMode = widget.initial.fixed < 0;
  late String fixed = dynamicMode ? '7' : widget.initial.fixed.toString();
  late List<List<String>> bands = [
    for (final b in widget.initial.bands)
      [for (final v in b.toJson()) v.toString()]
  ];
  bool busy = false;
  Future<void> save() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final r = Rule(
          id,
          name.trim(),
          dynamicMode ? -1 : int.tryParse(fixed) ?? -2,
          dynamicMode
              ? [
                  for (final a in bands)
                    Band.read(a.map((s) => int.tryParse(s) ?? -2).toList())
                ]
              : []);
      r.validate();
      final count =
          stock.lots.where((l) => id == 1 || stock.ruleFor(l).id == id).length;
      if (id != 0 &&
          count > 0 &&
          !await confirm(context, '保存并重算？', '将复核 $count 条相关批次的临期日期。')) return;
      await stock.saveRule(r);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) message(context, friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget band(List<String> a) {
    Widget cell(int i, String s) =>
        field(s, a[i], (v) => a[i] = v, keyboard: number);
    return KeyedSubtree(
        key: ObjectKey(a),
        child: panel(Column(children: [
          Row(children: [
            Expanded(child: UiText('区间 ${bands.indexOf(a) + 1}', style: bold)),
            IconButton(
                onPressed: () => setState(() => bands.remove(a)),
                icon: const Icon(Icons.delete_outline))
          ]),
          pair(cell(0, '起始天数（含）'), cell(1, '结束（不含，0 不限）')),
          strip([
            chip('固定天数', a[2] != '-1', () {
              if (a[2] == '-1') setState(() => a[2] = '1');
            }),
            chip('保质期比例', a[2] == '-1', () => setState(() => a[2] = '-1'))
          ]),
          if (a[2] == '-1') ...[
            pair(cell(3, '分子'), cell(4, '分母')),
            pair(cell(5, '额外天数'), cell(6, '最少提前天数'))
          ] else
            cell(2, '提前天数')
        ])));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(
          title: UiText(id == 0 ? '添加规则' : '编辑规则'),
          actions: [whiteAction('保存', save)]),
      body: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            field('规则名称', name, (s) => name = s),
            if (id != 1)
              strip([
                chip('固定天数', !dynamicMode,
                    () => setState(() => dynamicMode = false)),
                chip('动态区间', dynamicMode,
                    () => setState(() => dynamicMode = true))
              ]),
            if (!dynamicMode)
              field('到期前多少天进入临期', fixed, (s) => fixed = s, keyboard: number)
            else ...[
              heading('保质期区间'),
              for (final a in bands) band(a),
              OutlinedButton.icon(
                  onPressed: () => setState(
                      () => bands.add(['0', '0', '1', '1', '3', '0', '0'])),
                  icon: const Icon(Icons.add),
                  label: const UiText('添加区间'))
            ],
            const SizedBox(height: 20),
            FilledButton(
                onPressed: busy ? null : save, child: const UiText('保存规则'))
          ])));
}
