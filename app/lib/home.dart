part of 'main.dart';

/// P01 概览以批次计数，商品行汇总当前筛选结果，可展开定位到具体批次。
class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  String filter = '全部', search = '', order = '到期日', category = '';
  bool searching = false, opened = false;
  final expanded = <int>{};
  final selected = <int>{};
  bool selecting = false;
  RowData criteria = {};
  int lastSpace = stock.space;
  final query = TextEditingController();
  Future<void> searchBarcode({bool image = false}) async {
    await attempt(context, () async {
      final code = await readBarcode(image: image);
      if (!mounted || !searching || code == null) return;
      setState(() {
        search = code;
        query.text = code;
      });
      await stock.remember(code);
    });
  }

  final listing = ScrollController();
  int page = 0;
  void changeTab(int i) => setState(() => page = i);
  void leave() {
    selecting = false;
    selected.clear();
  }

  void reset([RowData? f]) {
    leave();
    criteria = f ?? {};
    category = '';
    search = '';
    query.clear();
    opened = searching = false;
    filter = '全部';
    expanded.clear();
  }

  String filterLabel(RowData f) {
    const names = {
      'word': '关键词',
      'category': '分类',
      'source': '来源',
      'brand': '品牌',
      'channel': '来源',
      'supplier': '供应商',
      'expiryFrom': '到期起',
      'expiryTo': '到期止',
      'boughtFrom': '购买起',
      'boughtTo': '购买止',
      'safe': '安全库存',
      'opened': '已开封',
      'direct': '仅本级',
      'pin': '置顶',
      'archived': '含归档'
    };
    return joinInfo([
      for (final e in f.entries)
        if (orgKeys.values.contains(e.key))
          (e.value as List)
              .map((id) => stock.node(id) == null ? '已移除' : stock.path(id))
              .join('、')
        else if (e.key == 'state')
          (e.value as List).join('、')
        else if (e.value == true)
          names[e.key]
        else
          '${names[e.key]} ${e.value}'
    ]);
  }

  void apply(RowData f) => setState(() => reset(f));
  Future<void> advanced([RowData? list]) async {
    final v = await go<RowData>(
        context,
        Filters(list == null ? criteria : jsonDecode(list['criteria']),
            list: list));
    if (mounted && v != null) apply(v);
  }

  void toggle(List<RowData> rows) => setState(() {
        final ids = rows.map((l) => l['id'] as int);
        if (ids.every(selected.contains)) {
          selected.removeAll(ids);
        } else {
          selected.addAll(ids);
        }
      });
  Future<void> quick(RowData p, List<RowData> rows) async {
    if (selecting) {
      toggle(rows);
      return;
    }
    final v = stock.prefs['multiLong'] == 1
        ? '多选'
        : await choose<String>(
            context, p['name'], {for (final s in stock.shortcuts) s: s});
    if (!mounted || v == null) return;
    if (v == '多选') {
      setState(() {
        selecting = true;
        selected.addAll(rows.map((l) => l['id'] as int));
      });
      return;
    }
    await runAction(context, p, rows, v);
  }

  void open(String name) {
    switch (name) {
      case '设置':
        setState(() => page = 1);
      case '高级筛选':
        advanced();
      case '多选':
        setState(() => selecting = true);
      default:
        go(
            context,
            <String, Widget>{
                  '库存总览': const Overview(),
                  '统计': const StatsPage(),
                  '归档与回收站': const ArchivePage(),
                  '库存日历': const CalendarPage(),
                  '期限计算器': const Calculator(),
                  '连续扫码': const ScanPage(),
                  '活动历史': const ActivityPage(),
                  '库存盘点': const AuditsPage(),
                  '临期规则': const RulesPage()
                }[name] ??
                Manage(name));
    }
  }

  Widget drawer() => Drawer(
          child: SafeArea(
              child: ListView(children: [
        ListTile(
            leading: const Icon(Icons.home_work_outlined, color: green),
            title: Text(stock.spaceName, style: bold),
            trailing: const Icon(Icons.swap_horiz),
            onTap: () {
              Navigator.pop(context);
              open('空间');
            }),
        const Divider(),
        for (final e in {
          '库存总览': Icons.inventory_2_outlined,
          '统计': Icons.bar_chart,
          '连续扫码': Icons.qr_code_scanner,
          '活动历史': Icons.history,
          '归档与回收站': Icons.restore_from_trash_outlined,
          '库存日历': Icons.calendar_month_outlined,
          '期限计算器': Icons.calculate_outlined,
          '库存盘点': Icons.fact_check_outlined,
          '高级筛选': Icons.tune
        }.entries)
          ListTile(
              leading: Icon(e.value),
              title: UiText(e.key),
              onTap: () {
                Navigator.pop(context);
                open(e.key);
              }),
        const Divider(),
        ListTile(
            title: const UiText('常用清单', style: bold),
            trailing: const Icon(Icons.tune),
            onTap: () {
              Navigator.pop(context);
              go(context, const LayoutEditor('侧栏清单'));
            }),
        for (final name in stock.layout('侧栏清单'))
          ListTile(
              title: UiText(name),
              leading: Icon(sideIcons[name]),
              onTap: () => browseSide(name)),
        const Divider(),
        ListTile(
            title: const UiText('智能清单', style: bold),
            trailing: IconButton(
                icon: const Icon(Icons.add),
                onPressed: () {
                  Navigator.pop(context);
                  advanced();
                })),
        for (final l in stock.lists)
          ListTile(
              title: Text(l['name']),
              subtitle:
                  UiText(stock.counts(jsonDecode(l['criteria'])), style: small),
              onTap: () {
                Navigator.pop(context);
                apply(jsonDecode(l['criteria']));
              },
              trailing: PopupMenuButton<String>(
                  itemBuilder: (_) => [
                        for (final k in ['编辑', '删除'])
                          PopupMenuItem(value: k, child: UiText(k))
                      ],
                  onSelected: (k) async {
                    Navigator.pop(context);
                    if (k == '编辑') {
                      await advanced(l);
                    } else if (await confirm(context, '删除清单？', '保留全部商品和库存。') &&
                        mounted) {
                      await attempt(context, () => stock.deleteList(l['id']));
                    }
                  })),
        for (final k in orgKeys.keys) ...[
          ListTile(
              title: UiText(k, style: bold),
              trailing: const Icon(Icons.settings_outlined),
              onTap: () {
                Navigator.pop(context);
                open(k);
              }),
          for (final n in stock.tree(k))
            ListTile(
                leading: Icon(Icons.circle, size: 12, color: Color(n['color'])),
                title: Text(stock.path(n['id'])),
                subtitle: UiText(
                    stock.counts({
                      orgKeys[k]!: [n['id']]
                    }),
                    style: small),
                onTap: () {
                  Navigator.pop(context);
                  apply({
                    orgKeys[k]!: [n['id']]
                  });
                })
        ]
      ])));

  late Timer clock;
  static const widgetChannel = MethodChannel('expiry/widget');
  Timer? widgetUpdate;
  void refreshWidgets() {
    widgetUpdate?.cancel();
    widgetUpdate = Timer(const Duration(milliseconds: 250), () async {
      try {
        await widgetChannel.invokeMethod(
            'refresh', Platform.isIOS ? widgetSnapshot(stock) : null);
      } on PlatformException {/* 下次前台刷新时重试 */}
    });
  }

  Future<void> fromWidget() async {
    final target =
        await widgetChannel.invokeMapMethod<String, dynamic>('destination');
    if (target == null || !mounted) {
      return;
    }
    final id = target['node'] as int;
    if (target['space'] != null && target['space'] != stock.space) {
      message(context, '组件范围已失效，请重新配置');
      refreshWidgets();
      return;
    }
    final node = stock.node(id);
    if (id != 0 && (node == null || node['space'] != stock.space)) {
      message(context, '组件范围已失效，请重新配置');
      return;
    }
    final state = target['state'];
    if (!['在用', '临期', '已过期', '已归档'].contains(state)) {
      return;
    }
    final scope = <String, dynamic>{
      if (node != null) orgKeys[node['kind']]!: [id]
    };
    final batch = stock.lots.where((l) => l['id'] == target['lot']).firstOrNull;
    if (batch != null &&
        stock.accepts(batch, stock.product(batch['pid']), scope)) {
      await go(context, Details(batch['pid'], batch['id']));
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      message(context, '请完成当前操作后再打开组件清单');
      return;
    }
    setState(() {
      reset(scope);
      page = 0;
      filter = state == '在用' ? '全部' : state;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid || Platform.isIOS) {
      stock.addListener(refreshWidgets);
      refreshWidgets();
      widgetChannel.setMethodCallHandler((call) async {
        if (call.method == 'openWidget') {
          await fromWidget();
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          fromWidget();
          if (Platform.isIOS) checkIosBackup();
        }
      });
    }
    refreshMinute();
  }

  void refreshMinute() {
    final now = DateTime.now();
    clock = Timer(
        Duration(milliseconds: 60005 - now.second * 1000 - now.millisecond),
        () {
      if (!mounted) return;
      if (day(DateTime.now()) != stock.now) {
        attempt(context, () async {
          await stock.load();
          await cleanRetiredImages();
        });
      } else if (stock.lots.any((l) => l['expiryTime'] != '') ||
          stock.cardPrefs['时间单位'] == '动态') {
        stock.load();
      } else {
        stock.minute = timeOf(DateTime.now());
      }
      refreshMinute();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      attempt(context, () async {
        await stock.load();
        await cleanRetiredImages();
        if (Platform.isIOS) await checkIosBackup();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isAndroid || Platform.isIOS) {
      stock.removeListener(refreshWidgets);
      widgetUpdate?.cancel();
      widgetChannel.setMethodCallHandler(null);
    }
    clock.cancel();
    query.dispose();
    listing.dispose();
    super.dispose();
  }

  void select(String s) => setState(() {
        if (listing.hasClients) listing.jumpTo(0);
        filter = s;
        expanded.clear();
      });

  Map<int, RowData> get productsById =>
      {for (final p in stock.products) p['id'] as int: p};

  List<RowData> matchingRows(Map<int, RowData> products) {
    return stock.lots.where((l) {
      final p = products[l['pid']]!;
      return stock.accepts(l, p, criteria) &&
          stock.accepts(l, p, {
            'word': search,
            if (opened) 'opened': true,
            if (category != '') 'category': category
          });
    }).toList();
  }

  bool inFilter(RowData l, String s) => s == '全部'
      ? l['qty'] > 0 ||
          criteria['archived'] == true ||
          criteria['state'] != null
      : stateOf(l, stock.now) == s;

  // CSV 页可先导入再导出。按当前条件重读，不能沿用进页面时的批次列表。
  List<RowData> visibleRows([List<RowData>? found]) =>
      (found ?? matchingRows(productsById))
          .where((l) => inFilter(l, filter))
          .toList();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (context, _) {
        if (lastSpace != stock.space) {
          reset();
          lastSpace = stock.space;
        }
        final grouped = stock.prefs['grouped'] == 1;
        final products = productsById;
        final categories = products.values
            .map((p) => p['category'] as String)
            .where((s) => s.isNotEmpty)
            .toSet();
        if (!categories.contains(category)) category = '';
        final found = matchingRows(products);
        final visible = visibleRows(found)
          ..sort((a, b) => stock.compareRows(a, b, order));
        selected.retainAll(visible.map((l) => l['id']));
        final picked =
            visible.where((l) => selected.contains(l['id'])).toList();
        final unread = stock.alerts.where((a) => a['seen'] == 0).length;
        final groups = <int, List<RowData>>{};
        for (final l in visible) {
          (groups[grouped ? l['pid'] : batchId(l)] ??= []).add(l);
        }
        final rows = groups.values.toList();
        if (grouped && order == '剩余库存') {
          rows.sort((a, b) => stock.compareRows(a.first, b.first, order,
              qtyA: sumLots(a), qtyB: sumLots(b)));
        }
        final gallery = stock.cardMode == '画廊';
        Widget item(int index) {
          final lots = rows[index], p = products[lots.first['pid']]!;
          final sorted = [...lots]..sort(byDate);
          final key = grouped ? p['id'] : -batchId(sorted.first);
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                card(p, sorted, grouped),
                if ((expanded.contains(key) || filter != '全部') &&
                    lots.length > 1)
                  for (final l in lots)
                    Padding(
                        padding: EdgeInsets.only(left: gallery ? 4 : 19),
                        child: card(p, [l], false, child: true))
              ]);
        }

        return PopScope(
            canPop: !selecting && page == 0,
            onPopInvokedWithResult: (popped, value) {
              if (!popped && selecting) {
                setState(leave);
              } else if (!popped && page != 0) {
                switchTab(0);
              }
            },
            child: Scaffold(
                drawer: page == 0 && !selecting && !searching ? drawer() : null,
                appBar: page > 1
                    ? null
                    : selecting
                        ? AppBar(
                            leading: IconButton(
                                icon: const Icon(Icons.close),
                                tooltip: ui('退出多选'),
                                onPressed: () => setState(leave)),
                            title: UiText(
                                '${picked.map((l) => l["pid"]).toSet().length} 种 / ${batchCount(picked)} 批'),
                            actions: [
                                IconButton(
                                    tooltip: ui('商品卡片'),
                                    onPressed: () =>
                                        go(context, const CardSettings()),
                                    icon:
                                        const Icon(Icons.view_agenda_outlined)),
                                whiteAction(
                                    selected.length == visible.length
                                        ? '取消全选'
                                        : '全选',
                                    () => toggle(visible))
                              ])
                        : AppBar(
                            title: searching && page == 0
                                ? TextField(
                                    autofocus: true,
                                    controller: query,
                                    onSubmitted: (s) {
                                      if (s.trim().isNotEmpty) {
                                        attempt(
                                            context, () => stock.remember(s));
                                      }
                                    },
                                    cursorColor: Colors.white,
                                    style: const TextStyle(color: Colors.white),
                                    decoration: InputDecoration(
                                        hintText: ui('名称、分类、条码或批号'),
                                        hintStyle: const TextStyle(
                                            color: Colors.white70),
                                        border: InputBorder.none),
                                    onChanged: (s) =>
                                        setState(() => search = s))
                                : Text(
                                    page == 0
                                        ? stock.spaces.length == 1
                                            ? ui('保质期管家')
                                            : stock.spaceName
                                        : ui('我的'),
                                    overflow: TextOverflow.ellipsis),
                            actions: page != 0
                                ? null
                                : [
                                    IconButton(
                                        tooltip: ui(searching ? '关闭搜索' : '搜索'),
                                        icon: Icon(searching
                                            ? Icons.close
                                            : Icons.search),
                                        onPressed: () => setState(() {
                                              query.clear();
                                              searching = !searching;
                                              search = '';
                                            })),
                                    if (searching)
                                      IconButton(
                                          tooltip: ui('扫码搜索'),
                                          icon:
                                              const Icon(Icons.qr_code_scanner),
                                          onPressed: searchBarcode),
                                    if (searching)
                                      IconButton(
                                          tooltip: ui('从图片识别条码'),
                                          icon: const Icon(Icons.image_search),
                                          onPressed: () =>
                                              searchBarcode(image: true)),
                                    if (!searching)
                                      IconButton(
                                          tooltip: ui('扫码入库'),
                                          icon:
                                              const Icon(Icons.qr_code_scanner),
                                          onPressed: () => go(
                                              context,
                                              EditPage(
                                                  scanFirst: true,
                                                  scope: criteria,
                                                  onFolder: (id) => apply({
                                                        'folder': [id]
                                                      })))),
                                    PopupMenuButton<String>(
                                        tooltip: ui('更多'),
                                        onSelected: (v) {
                                          if (v == 'CSV 导入导出') {
                                            go(context, CsvPage(visibleRows));
                                          } else {
                                            open(v);
                                          }
                                        },
                                        itemBuilder: (_) => [
                                              for (final s in [
                                                '连续扫码',
                                                if (visible.isNotEmpty) '多选',
                                                '库存总览',
                                                '统计',
                                                '库存日历',
                                                '期限计算器',
                                                '归档与回收站',
                                                '库存盘点',
                                                '活动历史',
                                                '高级筛选',
                                                'CSV 导入导出',
                                                '临期规则',
                                                '设置'
                                              ])
                                                PopupMenuItem(
                                                    value: s, child: UiText(s))
                                            ])
                                  ]),
                body: page == 2
                    ? const CalendarPage()
                    : page == 3
                        ? const StatsPage()
                        : page == 1
                            ? SettingsPage(current: visibleRows)
                            : inventoryBody(
                                [
                                    if (!selecting) ...[
                                      ColoredBox(
                                          color: green,
                                          child: Row(children: [
                                            for (final s in [
                                              '全部',
                                              '临期',
                                              '已过期',
                                              '已归档'
                                            ])
                                              metric(
                                                  batchCount(found.where((l) =>
                                                          inFilter(l, s)))
                                                      .toString(),
                                                  s == '全部'
                                                      ? criteria['archived'] ==
                                                                  true ||
                                                              criteria[
                                                                      'state'] !=
                                                                  null
                                                          ? '匹配'
                                                          : '在用'
                                                      : s,
                                                  () => select(s))
                                          ])),
                                      Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              10, 5, 0, 0),
                                          child: Align(
                                              alignment: Alignment.centerLeft,
                                              child: strip([
                                                for (final s in [
                                                  '全部',
                                                  if (filter == '临期' ||
                                                      filter == '已过期')
                                                    filter,
                                                  '正常',
                                                  '无到期日',
                                                ])
                                                  chip(
                                                      s == filter && s != '全部'
                                                          ? '$s ×'
                                                          : s,
                                                      s == filter,
                                                      () => select(s == filter
                                                          ? '全部'
                                                          : s))
                                              ]))),
                                      Padding(
                                          padding:
                                              const EdgeInsets.only(left: 10),
                                          child: Align(
                                              alignment: Alignment.centerLeft,
                                              child: strip([
                                                chip(
                                                    grouped
                                                        ? '商品视图 ▾'
                                                        : '批次视图 ▾',
                                                    false, () async {
                                                  final value = await choose(
                                                      context,
                                                      '显示方式',
                                                      {1: '商品视图', 0: '批次视图'});
                                                  if (value != null &&
                                                      context.mounted) {
                                                    await attempt(
                                                        context,
                                                        () => stock.preference(
                                                            'grouped', value));
                                                  }
                                                }),
                                                chip(
                                                    '${stock.cardMode} ▾',
                                                    false,
                                                    () => go(context,
                                                        const CardSettings())),
                                                chip('排序 · $order ▾', false,
                                                    () async {
                                                  final value = await choose(
                                                      context, '排序方式', {
                                                    for (final s in sortOptions)
                                                      s: s
                                                  });
                                                  if (value != null) {
                                                    setState(
                                                        () => order = value);
                                                  }
                                                }),
                                                chip(
                                                    criteria.isEmpty
                                                        ? '筛选'
                                                        : '编辑条件',
                                                    criteria.isNotEmpty,
                                                    advanced),
                                                chip(
                                                    '已开封',
                                                    opened,
                                                    () => setState(() =>
                                                        opened = !opened)),
                                                if (categories.isNotEmpty)
                                                  chip(
                                                      category == ''
                                                          ? '分类 ▾'
                                                          : category,
                                                      category != '', () async {
                                                    final value = await choose(
                                                        context, '分类', {
                                                      '': '全部分类',
                                                      for (final s
                                                          in categories)
                                                        s: s
                                                    });
                                                    if (value != null) {
                                                      setState(() =>
                                                          category = value);
                                                    }
                                                  }),
                                              ]))),
                                      if (searching &&
                                          search == '' &&
                                          stock.searches.isNotEmpty)
                                        strip([
                                          for (final s in stock.searches)
                                            chip(
                                                s,
                                                false,
                                                () => setState(() {
                                                      query.text = s;
                                                      search = s;
                                                    })),
                                          TextButton(
                                              onPressed: () =>
                                                  stock.remember(''),
                                              child: const UiText('清除历史'))
                                        ]),
                                      if (criteria.isNotEmpty)
                                        Row(children: [
                                          Expanded(
                                              child: TextButton(
                                                  onPressed: advanced,
                                                  child: UiText(
                                                      '${batchCount(visible)} 批 · ${filterLabel(criteria)}',
                                                      maxLines: 1,
                                                      overflow: TextOverflow
                                                          .ellipsis))),
                                          IconButton(
                                              tooltip: ui('清除条件'),
                                              onPressed: () => apply({}),
                                              icon: const Icon(Icons.clear))
                                        ]),
                                      if (unread > 0)
                                        TextButton.icon(
                                            onPressed: () => open('库存总览'),
                                            icon: const Icon(
                                                Icons.warning_amber_rounded,
                                                color: Colors.orange),
                                            label:
                                                UiText('安全库存 · $unread 项待查看')),
                                    ],
                                  ],
                                rows.isEmpty
                                    ? Center(
                                        child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                            const Icon(
                                                Icons.inventory_2_outlined,
                                                size: 54,
                                                color: green),
                                            const SizedBox(height: 14),
                                            UiText(
                                                stock.products.isEmpty
                                                    ? '还没有库存记录'
                                                    : '没有符合条件的批次',
                                                style: bold),
                                            const SizedBox(height: 8),
                                            if (stock.products.isEmpty)
                                              TextButton.icon(
                                                  onPressed: () => go(
                                                      context,
                                                      EditPage(
                                                          scope: criteria,
                                                          onFolder: (id) =>
                                                              apply({
                                                                'folder': [id]
                                                              }))),
                                                  icon: const Icon(Icons.add),
                                                  label:
                                                      const UiText('添加第一件商品'))
                                            else
                                              TextButton(
                                                  onPressed: () => setState(() {
                                                        reset();
                                                        searching =
                                                            opened = false;
                                                        search = '';
                                                      }),
                                                  child: const UiText('重置筛选'))
                                          ]))
                                    : null,
                                gallery ? (rows.length + 1) ~/ 2 : rows.length,
                                (c, i) => gallery
                                    ? pair(
                                        item(2 * i),
                                        2 * i + 1 < rows.length
                                            ? item(2 * i + 1)
                                            : const SizedBox.shrink())
                                    : item(i)),
                bottomNavigationBar: selecting
                    ? SafeArea(
                        child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: FilledButton(
                                onPressed: picked.isEmpty
                                    ? null
                                    : () async {
                                        if (await bulkDialog(context, picked) &&
                                            mounted) setState(leave);
                                      },
                                child: UiText(bulkTitle(picked)))))
                    : navigation()));
      });
  Widget inventoryBody(List<Widget> header, Widget? empty, int count,
          IndexedWidgetBuilder row) =>
      LayoutBuilder(builder: (context, size) {
        const padding = EdgeInsets.fromLTRB(10, 6, 10, 90);
        if (size.maxHeight < 420) {
          return CustomScrollView(controller: listing, slivers: [
            SliverToBoxAdapter(child: Column(children: header)),
            if (empty != null)
              SliverFillRemaining(hasScrollBody: false, child: empty)
            else
              SliverPadding(
                  padding: padding,
                  sliver:
                      SliverList.builder(itemCount: count, itemBuilder: row))
          ]);
        }
        return Column(children: [
          ...header,
          Expanded(
              child: empty == null
                  ? ListView.builder(
                      controller: listing,
                      padding: padding,
                      itemCount: count,
                      itemBuilder: row)
                  : Center(child: SingleChildScrollView(child: empty)))
        ]);
      });
  Widget card(RowData p, List<RowData> lots, bool group, {bool child = false}) {
    final l = lots.first, id = p['id'] as int;
    final data = stock.describe(p, lots);
    final gallery = stock.cardMode == '画廊';
    final key = group ? id : -batchId(l);
    final state = stateOf(data.nearest ?? l, stock.now, time: stock.minute);
    final name =
        child ? lotTitle(l) : joinInfo([if (p['pin'] == 1) '置顶', p['name']]);
    final controls = [
      if (selecting)
        Checkbox(
            tristate: true,
            value: lots.every((v) => selected.contains(v['id']))
                ? true
                : lots.any((v) => selected.contains(v['id']))
                    ? null
                    : false,
            onChanged: (_) => toggle(lots)),
      if (lots.length > 1 && filter == '全部')
        IconButton(
            tooltip: ui('展开批次'),
            icon: Icon(
                expanded.contains(key) ? Icons.expand_less : Icons.expand_more),
            onPressed: () => setState(() {
                  if (!expanded.add(key)) expanded.remove(key);
                }))
    ];
    final info = cardInfo(context, data, name, stock.fieldsFor(stock.cardMode),
        child: child, gallery: gallery);
    return panel(
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (!child && !group)
            UiText(lots.length > 1 ? '批次 #${batchId(l)}' : lotTitle(l),
                style: small),
          if (gallery) ...[info, Wrap(children: controls)] else
            Row(children: [Expanded(child: info), ...controls]),
          if (!selecting && lots.length == 1)
            Wrap(children: [
              for (final action in [
                if (l['qty'] > 0 && state != '已过期') '消耗',
                if (!isPortion(l)) '补货',
                if (l['opened'] == '' && p['pack'] != '' && l['qty'] > 0) '开封'
              ])
                TextButton(
                    onPressed: () => runAction(context, p, [l], action),
                    child: UiText(action))
            ])
        ]),
        accent: data.expired.isNotEmpty && data.options['混合状态'] != '未过期优先'
            ? colors['已过期']!
            : colors[state]!,
        onLongPress: () => quick(p, lots),
        onTap: selecting
            ? () => toggle(lots)
            : () => go(context,
                Details(id, group && filter == '全部' ? null : l['id'])));
  }
}
