part of 'main.dart';

Future<bool> saveCsv(String name, String value) async {
  final path = await device.invokeMethod<String>('csvPath');
  require(path != null, '当前设备无法导出');
  final file = File(path!);
  try {
    await file.writeAsString(value, flush: true);
    return await device.invokeMethod<bool>('writeCsv', {'name': name}) == true;
  } finally {
    if (await file.exists()) await file.delete();
  }
}

class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});
  @override
  State<CalendarPage> createState() => _CalendarState();
}

class _CalendarState extends State<CalendarPage> {
  String selected = today();
  String get month => selected.substring(0, 7);
  DateTime get first => date('$month-01');
  int get start => stock.prefs['weekStart'] ?? 1;
  bool get lunar => stock.prefs['lunar'] == 1;
  String? filter;
  List<String> labels = [];
  bool writing = false;
  @override
  void initState() {
    super.initState();
    if (lunar) loadLabels();
  }

  Future<void> loadLabels() async {
    final key = month;
    try {
      final values = await device.invokeListMethod<String>(
          'lunarMonth', {'year': first.year, 'month': first.month});
      if (mounted && key == month && values != null) {
        setState(() => labels = values);
      }
    } on PlatformException {
      if (mounted) message(context, '设备无法显示当前月份的农历');
    }
  }

  void select(String next) {
    final changed = !next.startsWith(month);
    setState(() {
      selected = next;
      if (changed) labels = [];
    });
    if (changed && lunar) loadLabels();
  }

  void turn(int delta) {
    if (month == '1000-01' && delta == -1 || month == '9999-12' && delta == 1) {
      return;
    }
    select(shift(day(first), delta, '月'));
  }

  Future<void> options() async {
    final types = stock.eventTypes;
    int week = start;
    bool show = lunar;
    final ok = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (c) => StatefulBuilder(
            builder: (c, update) => SafeArea(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const UiText('日历设置', style: bold),
                          pick<int>('每周起始日', week, weekStart,
                              (v) => update(() => week = v)),
                          SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const UiText('显示农历'),
                              value: show,
                              onChanged: (v) => update(() => show = v)),
                          heading('默认事件'),
                          Wrap(children: [
                            for (final t in eventNames)
                              chip(
                                  t,
                                  types.contains(t),
                                  () => update(() {
                                        if (!types.add(t)) types.remove(t);
                                      }))
                          ]),
                          FilledButton(
                              onPressed: types.isEmpty
                                  ? null
                                  : () => Navigator.pop(c, true),
                              child: const UiText('保存'))
                        ])))));
    if (!mounted || ok != true) return;
    await attempt(context, () async {
      await stock.preference('weekStart', week);
      await stock.preference('lunar', show ? 1 : 0);
      await stock.saveSetting('eventTypes', types.toList());
      if (mounted) setState(() => filter = null);
      if (show && mounted) await loadLabels();
    });
  }

  Future<void> export(List<StockEvent> rows) async {
    if (writing) return;
    setState(() => writing = true);
    try {
      await attempt(context, () async {
        final m = month;
        if (!await confirm(context, '导出 $m 全月活动？',
            '${stock.spaceName} · ${rows.length} 条事件，包含未勾选的类型。\n日期、事件类型、名称、详情。',
            yes: '导出')) return;
        final ok = await saveCsv('库存日历-$m.csv', monthCsv(rows));
        if (ok && mounted) message(context, '已保存 $m 全月活动');
      });
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Widget cell(int d, List<StockEvent> rows) {
    final key = '$month-${d.toString().padLeft(2, "0")}';
    final active = key == selected;
    Color dot = muted;
    for (final state in ['正常', '临期', '已过期']) {
      if (rows.any((e) => e.rows.any((r) => stateOf(r, stock.now) == state))) {
        dot = colors[state]!;
      }
    }
    return Expanded(
        child: InkWell(
            onTap: () => select(key),
            child: Container(
                margin: const EdgeInsets.all(1),
                padding: const EdgeInsets.symmetric(vertical: 3),
                decoration: BoxDecoration(
                    color: active ? green : null,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                        color: key == stock.now
                            ? (active ? Colors.lightGreenAccent : green)
                            : Colors.transparent,
                        width: 1.5)),
                child: Column(children: [
                  UiText('$d',
                      style: TextStyle(
                          color: active ? Colors.white : null,
                          fontWeight: key == stock.now
                              ? FontWeight.bold
                              : FontWeight.normal)),
                  if (lunar)
                    FittedBox(
                        child: UiText(labels.length >= d ? labels[d - 1] : ' ',
                            style: TextStyle(
                                fontSize: 10,
                                color: active ? Colors.white : muted))),
                  Container(
                      height: 6,
                      width: 6,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: rows.isEmpty ? Colors.transparent : dot,
                          border: active && rows.isNotEmpty
                              ? Border.all(color: Colors.white)
                              : null))
                ]))));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (context, _) {
        final all = stock.eventsOf(month);
        int count(String name) => all.where((r) => r.kind == name).length;
        final types = stock.eventTypes;
        final daysInMonth = DateTime.utc(first.year, first.month + 1, 0).day;
        final offset = monthOffset(first, start);
        final events = <int, List<StockEvent>>{};
        for (final e in all) {
          if (filter == null
              ? types.contains(e.kind)
              : filter == '全部事件' || e.kind == filter) {
            (events[date(e.when).day] ??= []).add(e);
          }
        }
        final current = events[date(selected).day] ?? [];
        return Scaffold(
            appBar: AppBar(title: const UiText('库存日历'), actions: [
              IconButton(
                  tooltip: ui('日历设置'),
                  onPressed: options,
                  icon: const Icon(Icons.tune))
            ]),
            body: ListView(padding: const EdgeInsets.all(10), children: [
              Row(children: [
                IconButton(
                    tooltip: ui('上月'),
                    onPressed: () => turn(-1),
                    icon: const Icon(Icons.chevron_left)),
                Expanded(
                    child: UiText(month,
                        textAlign: TextAlign.center, style: bold)),
                TextButton(
                    onPressed: () => select(today()),
                    child: const UiText('今天')),
                IconButton(
                    tooltip: ui('下月'),
                    onPressed: () => turn(1),
                    icon: const Icon(Icons.chevron_right))
              ]),
              GestureDetector(
                  onHorizontalDragEnd: (d) {
                    if ((d.primaryVelocity ?? 0).abs() > 120) {
                      turn(d.primaryVelocity! < 0 ? 1 : -1);
                    }
                  },
                  child: Column(children: [
                    Row(children: [
                      for (int i = 0; i < 7; i++)
                        Expanded(
                            child: Center(
                                child: Text(ui('一二三四五六日')[(start - 1 + i) % 7],
                                    style: small)))
                    ]),
                    for (int w = 0; w < 6; w++)
                      Row(children: [
                        for (int i = w * 7 - offset + 1;
                            i <= w * 7 - offset + 7;
                            i++)
                          if (i < 1 || i > daysInMonth)
                            const Spacer()
                          else
                            cell(i, events[i] ?? [])
                      ])
                  ])),
              UiText(
                  '本月新增 ${count("添加")} · 到期 ${count("到期")} · 归档 ${count("归档")}',
                  style: small),
              strip([
                for (final t in ['默认', '全部事件', ...eventNames])
                  chip(t, (filter ?? '默认') == t,
                      () => setState(() => filter = t == '默认' ? null : t))
              ]),
              heading('$selected · ${current.length} 条事件'),
              if (current.isEmpty)
                UiText(all.isEmpty ? '本月没有活动数据' : '当天没有符合条件的事件', style: small),
              for (final e in current)
                panel(ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${ui(e.kind)} · ${e.product["name"]}',
                        style: bold),
                    subtitle: UiText(
                        joinInfo([
                          e.detail,
                          stock.path(e.rows.first['folder']),
                          remain(e.rows.first)
                        ]),
                        style: small),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      final row = await chooseLot(context, e.rows);
                      if (row != null && context.mounted) {
                        go(context, Details(row['pid'], row['id']));
                      }
                    })),
              OutlinedButton.icon(
                  onPressed: writing || all.isEmpty ? null : () => export(all),
                  icon: const Icon(Icons.file_download_outlined),
                  label: const UiText('导出本月活动（CSV）'))
            ]));
      });
}
