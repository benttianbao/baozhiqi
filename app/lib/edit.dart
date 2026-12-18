part of 'main.dart';

Future<void> removeFile(String path) async {
  try {
    final file = File(path);
    if (file.parent.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ==
            'images' &&
        file.uri.pathSegments.last.startsWith('product-') &&
        file.path.endsWith('.jpg') &&
        await file.exists()) await file.delete();
  } on FileSystemException {/* 已保存的档案不因临时图片清理失败而回滚。 */}
}

class EditPage extends StatefulWidget {
  final RowData? product, lot, seed, calculation;
  final bool scanFirst, formatOnOpen;
  final ValueChanged<int>? onFolder;
  final RowData scope;
  const EditPage(
      {super.key,
      this.product,
      this.lot,
      this.seed,
      this.calculation,
      this.scope = const {},
      this.onFolder,
      this.formatOnOpen = false,
      this.scanFirst = false});
  @override
  State<EditPage> createState() => _EditState();
}

class _EditState extends State<EditPage> {
  late RowData p, l;
  late List<String> images;
  final added = <String>{};
  late List<String> names, ratios;
  int unitRevision = 0;
  int form = 0, pack = -1, unit = 0;
  String qty = '1', life = '', period = '', manualDate = '';
  bool busy = false;
  late String initialBatch;
  String basisInput = '', usesInput = '';
  String get batchInput => jsonEncode(
      [l, life, period, manualDate, qty, unit, basisInput, usesInput]);
  @override
  void initState() {
    super.initState();
    bind(widget.product ?? widget.seed, widget.lot);
    if (widget.calculation != null) {
      l.addAll(widget.calculation!);
      life = l['life'].toString();
      manualDate = l['original'];
    }
    if (widget.calculation != null || widget.scanFirst || p['barcode'] != '') {
      temporary.add('条码');
    }
    if (widget.formatOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          nameAfterScan();
        }
      });
    }
    if (widget.scanFirst) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) scan();
      });
    }
  }

  @override
  void dispose() {
    for (final path in added) {
      removeFile(path);
    }
    super.dispose();
  }

  final temporary = <String>{};
  bool adjustedModules = false;
  Future<void> category() async {
    final choices = {
      '食品',
      '药品',
      '化妆品',
      ...stock.templatesByCategory.keys,
      ...stock.products.map((r) => r['category'] as String)
    }..remove('');
    final key = await choose<String>(context, '选择分类',
        {'': '不分类', for (final v in choices) v: v, '\u0000': '自定义分类…'});
    if (key == null || !mounted) return;
    final next = key == '\u0000'
        ? await ask(context, '分类名称', value: p['category'])
        : key;
    if (next != null && mounted) setState(() => p['category'] = next.trim());
  }

  Future<void> location() async {
    final id = await choose<int>(
        context, '存放位置', {0: '未设置', ...paths('位置'), -1: '管理位置…'});
    if (id == null || !mounted) return;
    if (id == -1) {
      await go(context, const Manage('位置'));
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      manualLocation = true;
      l['location'] = id;
    });
  }

  Future<void> tags() async {
    var tags = tagsOf(l);
    await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (c) => StatefulBuilder(
            builder: (c, change) => SafeArea(
                    child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(16),
                        children: [
                      chooseTags('标签', tags, (v) => change(() => tags = v)),
                      TextButton(
                          onPressed: () async {
                            await go(c, const Manage('标签'));
                            if (c.mounted) change(() {});
                          },
                          child: const UiText('管理标签')),
                      FilledButton(
                          onPressed: () {
                            setState(() {
                              manualTags = true;
                              l['tags'] = jsonEncode(tags);
                            });
                            Navigator.pop(c);
                          },
                          child: const UiText('确定'))
                    ]))));
  }

  bool manualLocation = false, manualTags = false;
  void applyFolder(int id) {
    final f = stock.node(id)!;
    l['folder'] = id;
    if (widget.lot == null) {
      if (!manualLocation && stock.enabled('关联位置')) {
        l['location'] = f['location'];
      }
      if (!manualTags && stock.enabled('关联标签')) l['tags'] = f['tags'];
    }
  }

  void bind(RowData? product, RowData? lot) {
    manualTags = manualLocation = false;
    p = {
      ...productDefaults(),
      ...productInfo,
      'units': jsonEncode({stock.favoriteUnits.first: 1}),
      'listCurrency': stock.preferredCurrencies.first,
      ...?product
    };
    l = {
      ...lotDefaults(),
      ...lotInfo,
      'location': 0,
      'tags': '[]',
      'supplier': '',
      'lifeUnit': stock.option('默认期限单位'),
      'made': stock.option('默认生产日') == '留空'
          ? ''
          : inputShortcut(stock.option('默认生产日'), today()),
      'auto': switch (stock.option('期限模式')) {
        '直接指定' => 0,
        '沿用上次' => stock.prefValue('entryAuto', 1),
        _ => 1
      },
      'currency': stock.preferredCurrencies.first,
      'space': stock.space,
      'inclusive': stock.inclusive ? 1 : 0,
      ...?lot
    };
    if (lot == null) applyFolder(stock.defaultFolder);
    if (lot == null && product?['id'] != null) {
      final prior = stock.batches(p['id']).lastOrNull;
      if (prior != null) {
        for (final k in [
          'life',
          'lifeUnit',
          'precise',
          'period',
          'periodUnit',
          'rule',
          'place',
          'folder',
          'tags',
          'location',
          'auto'
        ]) {
          if (k == 'folder' && !stock.enabled('关联文件夹') ||
              k == 'tags' && !stock.enabled('关联标签') ||
              k == 'location' && !stock.enabled('关联位置')) continue;
          if (k == 'auto' && stock.option('期限模式') != '自动推算') continue;
          l[k] = prior[k];
        }
      }
    }
    if (lot == null) {
      for (final key in ['folder', 'location', 'tags']) {
        if (!stock.enabled(
            {'folder': '关联文件夹', 'location': '关联位置', 'tags': '关联标签'}[key]!)) {
          continue;
        }
        final ids = (widget.scope[key] as List?)
                ?.where((id) => stock.node(id)?['space'] == stock.space)
                .toList() ??
            [];
        if (ids.isEmpty) continue;
        if (key == 'tags') {
          l['tags'] = jsonEncode({...tagsOf(l), ...ids}.toList());
          manualTags = true;
        } else if (ids.length == 1) {
          if (key == 'folder') {
            applyFolder(ids.single);
          } else {
            l['location'] = ids.single;
            manualLocation = true;
          }
        }
      }
    }
    final u = units(p);
    names = u.keys.toList();
    ratios = ['1'];
    for (int i = 1; i < names.length; i++) {
      ratios.add((u[names[i]]! ~/ u[names[i - 1]]!).toString());
    }
    pack = names.indexOf(p['pack']);
    unit = lot != null
        ? 0
        : pack < 0
            ? 0
            : pack;
    qty = lot == null ? '1' : decimal(l['qty']);
    images = photos(p);
    life = l['life'] == 0 ? '' : l['life'].toString();
    period = l['period'] == 0 ? '' : l['period'].toString();
    manualDate = l['original'];
    // 旧记录可能只有到期日，却仍标记为自动推算。编辑其他资料不能清空原日期。
    if (lot != null &&
        manualDate.isNotEmpty &&
        l['auto'] == 1 &&
        (life.isEmpty || l['made'] == '')) {
      l['auto'] = 0;
      l['precise'] = (l['originalTime'] ?? '') == '' ? 0 : 1;
    }
    basisInput = l['purchaseQty'] == 0 ? '' : decimal(l['purchaseQty']);
    usesInput = l['uses'] == 0 ? '' : l['uses'].toString();
    initialBatch = batchInput;
    form++;
  }

  // 只带走当前表单新增的图片，原档案的图片不能串到另一个商品。
  void switchProduct(RowData? target, {String? code, bool keepBatch = false}) {
    if (target?['id'] == p['id']) {
      if (code != null) {
        p['barcode'] = code;
        form++;
      }
      return;
    }
    final pendingImages = images.where(added.contains).toList();
    final prior = l,
        priorBasis = basisInput,
        priorUses = usesInput,
        priorLife = life,
        priorPeriod = period,
        priorManual = manualDate;
    final name = names[unit].trim(), q = qty;
    final preserve = keepBatch || batchInput != initialBatch;
    bind(target, null);
    if (code != null) p['barcode'] = code;
    images.addAll(pendingImages);
    if (!preserve) return;
    l = prior;
    basisInput = priorBasis;
    usesInput = priorUses;
    life = priorLife;
    period = priorPeriod;
    manualDate = priorManual;
    unit = names.indexOf(name);
    if (unit < 0) {
      unit = 0;
      qty = '';
    } else {
      qty = q;
    }
  }

  Future<void> link(List<RowData> choices, {String? code}) async {
    final selected = await choose<int>(context, '选择商品并新增批次', {
      for (final v in choices)
        v['id']: joinInfo([v['name'], info(v), v['barcode']]),
      0: '单独新建商品'
    });
    if (selected == null || !mounted) return;
    setState(() => switchProduct(selected == 0 ? null : stock.product(selected),
        code: code));
    if (qty == '') message(context, '商品单位不同，请重新填写数量');
  }

  Future<void> matchHistory(String raw) async {
    final code = raw.trim();
    if (code.isEmpty || widget.lot != null || p['id'] != null) return;
    final same = stock.products.where((v) => v['barcode'] == code).toList();
    if (same.isEmpty) return;
    if (same.length > 1 ||
        ['name', 'brand', 'spec', 'category'].any((k) => p[k] != '')) {
      await link(same, code: code);
    } else {
      setState(() => switchProduct(same.single, code: code));
      message(context, '已从历史记录填充 · ${p["name"]}');
    }
  }

  Future<void> nameAfterScan() async {
    if (p['id'] == null) return;
    String? format = stock.option('扫码名称');
    if (format == '每次询问') {
      format = await choose<String>(context, '选择商品名称', {
        for (final k in optionLists['扫码名称']!.take(3))
          k: '$k · ${scanName(p, k)}'
      });
    }
    if (!mounted || format == null) return;
    setState(() {
      p['name'] = scanName(p, format!);
      form++;
    });
  }

  Future<void> scan({bool fromImage = false}) => attempt(context, () async {
        final code = await readBarcode(image: fromImage);
        if (code == null || code.isEmpty || !mounted) return;
        temporary.add('条码');
        final same = stock.products.where((v) => v['barcode'] == code).toList();
        if (same.isNotEmpty && widget.lot == null) {
          if (same.length == 1) {
            setState(() => switchProduct(same.single, code: code));
            message(
                context,
                qty == ''
                    ? '商品单位不同，请重新填写数量'
                    : '已从历史记录填充 · ${p['name']}，可切换为新商品');
          } else {
            await link(same, code: code);
          }
          if (mounted && p['barcode'] == code) await nameAfterScan();
        } else if (widget.lot == null && p['id'] != null) {
          setState(() => switchProduct(null, code: code));
          message(context, '条码未匹配，已切换到新商品');
        } else {
          if (p['id'] != null &&
              p['barcode'] != code &&
              !await confirm(context, '更改商品条码？', '此商品的所有批次将共用新条码。')) return;
          if (!mounted) return;
          setState(() {
            p['barcode'] = code;
            form++;
          });
        }
      });
  Future<void> image() async {
    final method =
        await choose(context, '添加商品图片', {'camera': '拍照', 'pick': '从相册选择'});
    if (method == null || !mounted) return;
    await attempt(context, () async {
      final path = await device.invokeMethod<String>(method);
      if (path == null) return;
      if (!mounted) {
        await removeFile(path);
        return;
      }
      setState(() {
        images.add(path);
        added.add(path);
      });
    });
  }

  int durationValue(String s) {
    if (s.trim().isEmpty) return 0;
    final n = int.tryParse(s) ?? -1;
    require(n >= 0 && n <= 365000, '保质期须为有效的非负整数');
    return n;
  }

  (String, String) original() {
    final precise = l['precise'] == 1;
    if (l['auto'] == 0) {
      return (
        manualDate,
        precise && manualDate != '' ? validTime(l['originalTime'] ?? '') : ''
      );
    }
    final n = durationValue(life);
    if (n == 0 && l['lifeUnit'] != '小时') return ('', '');
    return deadline(
        l['made'],
        precise || l['lifeUnit'] == '小时' ? validTime(l['madeTime'] ?? '') : '',
        n,
        l['lifeUnit'],
        inclusive: l['inclusive'] == 1);
  }

  Widget clockField(String label, String key) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: UiText(label),
      trailing:
          UiText(l[key] == null || l[key] == '' ? '选择时刻' : l[key], style: bold),
      onTap: () async {
        final old = l[key] as String?;
        final t = await showTimePicker(
            context: context,
            initialTime: old == null || old == ''
                ? TimeOfDay.now()
                : TimeOfDay(
                    hour: int.parse(old.substring(0, 2)),
                    minute: int.parse(old.substring(3))));
        if (t != null && mounted) {
          setState(() => l[key] =
              '${t.hour.toString().padLeft(2, "0")}:${t.minute.toString().padLeft(2, "0")}');
        }
      });

  Map<String, int> conversion() {
    final out = <String, int>{};
    int factor = 1;
    for (int i = 0; i < names.length; i++) {
      final key = names[i].trim(), n = int.tryParse(ratios[i]) ?? 0;
      require(key != '' && !out.containsKey(key), '单位名称不能为空或重复');
      require(n >= (i == 0 ? 1 : 2) && n <= 1000000000 ~/ factor,
          '请填写有效的整数换算倍数，至少为 2');
      factor *= n;
      out[key] = factor;
    }
    return out;
  }

  Future<void> save({bool again = false, bool repeat = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final u = conversion();
      p['name'] = p['name'].trim();
      p['barcode'] = p['barcode'].trim();
      require(p['name'] != '', '请填写商品名称');
      p['units'] = jsonEncode(u);
      p['pack'] = pack < 0 ? '' : names[pack].trim();
      l['qty'] = quantity(qty, u[names[unit].trim()]!);
      l['life'] = durationValue(life);
      l['period'] = durationValue(period);
      require(l['period'] == 0 || pack >= 0, '请先选择开封单位');
      require(l['auto'] == 0 || l['life'] == 0 || l['made'] != '',
          '请填写生产日期或切换为直接指定到期日');
      l['uses'] =
          usesInput.trim().isEmpty ? 0 : int.tryParse(usesInput.trim()) ?? -1;
      l['purchaseQty'] = l['paid'] == ''
          ? 0
          : basisInput.trim().isEmpty
              ? l['qty']
              : quantity(basisInput);
      checkProductInfo(p);
      checkLotInfo(l);
      final end = original();
      l['original'] = end.$1;
      l['originalTime'] = end.$2;
      if (l['precise'] != 1 || l['made'] == '') l['madeTime'] = '';
      if (p['id'] == null) {
        final same = matches(stock.products, p);
        if (same.isNotEmpty) {
          final selected = await choose<int>(context, '发现相似商品，如何保存？', {
            for (final v in same)
              v['id']: '关联 ${joinInfo([v['name'], info(v), v['barcode']])}',
            0: '仍然单独新建商品'
          });
          if (!mounted || selected == null) return;
          if (selected != 0) {
            setState(
                () => switchProduct(stock.product(selected), keepBatch: true));
            message(context, '已关联，请核对商品单位和数量后再次保存');
            return;
          }
        }
      }
      final old = p['id'] == null ? <String>[] : photos(stock.product(p['id']));
      p['photos'] = jsonEncode(images);
      final saved = [...images];
      final pending = added.intersection(saved.toSet());
      added.removeAll(pending);
      try {
        await stock.save(p, l, rememberMode: widget.lot == null);
      } catch (_) {
        if (mounted) {
          added.addAll(pending);
        } else {
          for (final path in pending) {
            await removeFile(path);
          }
        }
        rethrow;
      }
      for (final path in old.where((s) => !saved.contains(s))) {
        await removeFile(path);
      }
      if (!mounted) return;
      final destination = stock.option('保存后');
      if (again || repeat || widget.lot == null && destination == '再加一次') {
        setState(() {
          final prev = l;
          temporary.clear();
          adjustedModules = false;
          bind(null, null);
          for (final k in ['folder', 'tags', 'location']) {
            l[k] = prev[k];
          }
          initialBatch = batchInput;
        });
        message(context, '已入库');
        if (again) await scan();
      } else {
        if (widget.lot == null && destination == '所在文件夹') {
          widget.onFolder?.call(l['folder']);
        }
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) message(context, friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget calendar(String title, String k) {
    final s = k == 'original' ? manualDate : l[k] as String;
    void set(String value) => setState(() {
          if (k == 'original') {
            manualDate = value;
          } else {
            l[k] = value;
          }
        });
    return ListTile(
        contentPadding: EdgeInsets.zero,
        title: UiText(title, style: small),
        subtitle: Text(pretty(s), style: const TextStyle(fontSize: 16)),
        trailing: s == ''
            ? const Icon(Icons.calendar_today_outlined, size: 20)
            : IconButton(
                onPressed: () => set(''), icon: const Icon(Icons.clear)),
        onTap: () async {
          final chosen = await inputDate(context, title, s);
          if (chosen != null && mounted) set(chosen);
        });
  }

  Widget duration(String title, bool after) {
    final key = after ? 'periodUnit' : 'lifeUnit';
    return pair(
        field(
            title,
            after ? period : life,
            (v) => setState(() {
                  if (after) {
                    period = v;
                  } else {
                    life = v;
                  }
                }),
            keyboard: number,
            hint: '选填'),
        pick(
            '单位',
            l[key] as String,
            const {'小时': '小时', '天': '天', '周': '周', '月': '月', '年': '年'},
            (v) => setState(() {
                  l[key] = v;
                  if (!after && v == '小时') l['precise'] = 1;
                })),
        first: 2);
  }

  @override
  Widget build(BuildContext context) {
    Widget currency(String label, RowData row, String key) => pick<String>(
        label,
        row[key],
        {
          for (final code in {...stock.preferredCurrencies, row[key] as String})
            code: code
        },
        (v) => setState(() => row[key] = v));
    final auto = l['auto'] == 1;
    final options = {
      for (int i = 0; i < names.length; i++)
        i: names[i].trim() == '' ? '单位 ${i + 1}' : names[i]
    };
    String expiry = '', critical = '', expiryTime = '';
    try {
      final end = original();
      (expiry, expiryTime) = effectiveEnd({
        ...l,
        'original': end.$1,
        'originalTime': end.$2,
        'period': durationValue(period)
      });
      critical =
          stock.ruleFor(l).critical(l['made'], expiry, stock.rules[1]!.fixed);
    } on FormatException {
      critical = '输入无效';
    }
    final base = stock.entryFields(p['category']);
    if (temporary.contains('条码') && !base.contains('条码')) {
      base.insert(base.indexOf('名称') + 1, '条码');
    }
    final visible = <String>{...base, ...temporary};
    if (!adjustedModules &&
        widget.lot != null &&
        !stock.templatesByCategory.containsKey(p['category']) &&
        !stock.templatesByCategory.containsKey('')) visible.addAll(extraFields);
    Widget scanner() => Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
              tooltip: ui('从图片识别条码'),
              icon: const Icon(Icons.image_search, color: green),
              onPressed: () => scan(fromImage: true)),
          IconButton(
              tooltip: ui('扫码'),
              icon: const Icon(Icons.qr_code_scanner, color: green),
              onPressed: scan)
        ]);
    Widget module(String name) => Column(
        key: ValueKey(name),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: switch (name) {
          '名称' => <Widget>[
              if (widget.lot == null && stock.products.isNotEmpty)
                OutlinedButton.icon(
                    onPressed: () => link(stock.products),
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: UiText(p['id'] == null
                        ? '选择已有商品'
                        : '已关联 ${p['name']} · 切换商品')),
              if (p['id'] != null)
                const UiText('商品资料、图片和单位由所有批次共用。', style: small),
              field('名称（必填）', p['name'], (s) => p['name'] = s,
                  hint: '例如 鲜牛奶',
                  suffix: visible.contains('条码') ? null : scanner()),
            ],
          '图片' => <Widget>[
              const SizedBox(height: 10),
              strip([
                for (final path in images)
                  Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                          onTap: () async {
                            final index = images.indexOf(path);
                            final option = await choose(context, '图片管理', {
                              if (index > 0) 1: '设为封面',
                              if (index > 1) 3: '向前移动',
                              if (index + 1 < images.length) 4: '向后移动',
                              2: '移除图片'
                            });
                            if (option != null && mounted) {
                              setState(() {
                                images.remove(path);
                                if (option == 1) images.insert(0, path);
                                if (option == 3) {
                                  images.insert(index - 1, path);
                                }
                                if (option == 4) {
                                  images.insert(index + 1, path);
                                }
                              });
                              if (option == 2 && added.remove(path)) {
                                await removeFile(path);
                              }
                            }
                          },
                          child: Stack(children: [
                            photo(path, size: 78),
                            if (images.first == path) pill('封面', green)
                          ]))),
                OutlinedButton.icon(
                    onPressed: image,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: const UiText('添加图片'))
              ]),
            ],
          '条码' => <Widget>[
              field('条码 / 店内码', p['barcode'], (s) => p['barcode'] = s,
                  submitted: matchHistory, suffix: scanner()),
            ],
          '品牌' => <Widget>[
              field('品牌', p['brand'], (s) => p['brand'] = s),
            ],
          '规格' => <Widget>[
              field('规格', p['spec'], (s) => p['spec'] = s),
            ],
          '商品扩展资料' => <Widget>[
              ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const UiText('商品扩展资料'),
                  subtitle: const UiText('各批次共用 · 容量、评分、标价与详情', style: small),
                  children: [
                    pair(
                        field('容量', p['capacity'], (v) => p['capacity'] = v,
                            hint: '如 250 ml'),
                        pick<int>(
                            '评分',
                            p['rating'],
                            {0: '未评分', for (int i = 1; i <= 5; i++) i: '$i 星'},
                            (v) => setState(() => p['rating'] = v))),
                    pair(
                        field('商品标价', p['listPrice'], (v) => p['listPrice'] = v,
                            keyboard: number),
                        currency('标价币种', p, 'listCurrency')),
                    field('商品详情', p['description'], (v) => p['description'] = v)
                  ]),
            ],
          '保质期' => <Widget>[
              strip([
                chip('按保质期算到期日', auto, () => setState(() => l['auto'] = 1)),
                chip('直接指定到期日', !auto, () => setState(() => l['auto'] = 0))
              ]),
              if (auto)
                duration('保质期', false)
              else
                calendar('原到期日', 'original'),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const UiText('精确到时分'),
                  value: l['precise'] == 1,
                  onChanged: (v) => setState(() {
                        if (!v && auto && l['lifeUnit'] == '小时') {
                          message(context, '请先将保质期单位改为天、周、月或年');
                          return;
                        }
                        l['precise'] = v ? 1 : 0;
                      })),
              if (l['precise'] == 1) ...[
                if (auto || l['made'] != '') clockField('生产时刻', 'madeTime'),
                if (!auto) clockField('到期时刻', 'originalTime'),
              ],
              if (l['opened'] != '' &&
                  (l['periodUnit'] == '小时' || l['precise'] == 1))
                clockField('开封时刻', 'openedTime'),
              UiText('实际到期日  ${pretty(expiry)} $expiryTime', style: bold),
            ],
          '生产日期' => <Widget>[
              calendar('生产日期', 'made'),
            ],
          '到期提醒' => <Widget>[
              pick<int>(
                  '临期规则',
                  l['rule'],
                  {
                    0: '跟随默认 · ${stock.ruleFor({...l, 'rule': 0}).name}',
                    for (final r in stock.rules.values) r.id: r.name
                  },
                  (v) => setState(() => l['rule'] = v)),
              UiText('临期日  ${pretty(critical)}', style: small),
              if (l['auto'] == 1 && l['lifeUnit'] != '小时')
                UiText(l['inclusive'] == 1 ? '保质期含生产当天' : '从生产次日计日',
                    style: small),
            ],
          '开封后保质期' => <Widget>[
              duration('开封后保质期', true),
              if (!visible.contains('包装换算'))
                pick('开封单位', pack, {-1: '无需开封管理', ...options},
                    (v) => setState(() => pack = v)),
            ],
          '包装换算' => <Widget>[
              const UiText('从最小单位开始填写。例如先填 ml，再添加盒和箱。', style: small),
              for (int i = 1; i < names.length; i++)
                Row(children: [
                  Expanded(
                      child: field(
                          '包装单位', names[i], (v) => setState(() => names[i] = v),
                          hint: i == 1 ? '盒' : '箱')),
                  const SizedBox(width: 10),
                  Expanded(
                      child: field('每${options[i]}含多少${options[i - 1]}',
                          ratios[i], (s) => ratios[i] = s,
                          keyboard: number, hint: i == 1 ? '250' : '12')),
                  IconButton(
                      onPressed: i != names.length - 1
                          ? null
                          : () => setState(() {
                                names.removeLast();
                                ratios.removeLast();
                                if (pack == i) pack = -1;
                                if (unit == i) unit = 0;
                              }),
                      icon: const Icon(Icons.remove_circle_outline))
                ]),
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      onPressed: () => setState(() {
                            names.add('');
                            ratios.add('');
                          }),
                      icon: const Icon(Icons.add),
                      label: const UiText('添加换算单位'))),
              pick('开封单位', pack, {-1: '无需开封管理', ...options},
                  (v) => setState(() => pack = v)),
            ],
          '数量' => <Widget>[
              pair(
                  field('数量', qty, (v) => qty = v,
                      keyboard: number, key: ValueKey('qty-$unit')),
                  pick('库存单位', unit, options, (v) {
                    if (widget.lot != null && v != unit) {
                      try {
                        final u = conversion().values.toList();
                        final q = quantity(qty, u[unit]);
                        require(q % u[v] == 0, '无法精确换算，请重新输入数量');
                        qty = decimal(q ~/ u[v]);
                      } catch (e) {
                        qty = '';
                        message(context, friendly(e));
                      }
                    }
                    setState(() => unit = v);
                  })),
            ],
          '单位' => <Widget>[
              field('基础单位', names.first, (s) => setState(() => names[0] = s),
                  key: ValueKey('base-$unitRevision'),
                  locked: p['id'] != null,
                  suffix: p['id'] != null
                      ? null
                      : IconButton(
                          tooltip: ui('常用单位'),
                          icon: const Icon(Icons.expand_more),
                          onPressed: () async {
                            final name = await choose<String>(context, '常用单位',
                                {for (final u in stock.favoriteUnits) u: u});
                            if (mounted && name != null) {
                              setState(() {
                                names[0] = name;
                                unitRevision++;
                              });
                            }
                          })),
            ],
          '文件夹' => <Widget>[
              pick<int>('文件夹', l['folder'], paths('文件夹'),
                  (v) => setState(() => applyFolder(v))),
            ],
          '批号' => <Widget>[
              field('批号', l['code'], (v) => l['code'] = v),
            ],
          '存放位置' => <Widget>[
              field('存放位置', l['place'], (v) => l['place'] = v),
            ],
          '购买日期' => <Widget>[
              calendar('购买日期', 'bought'),
            ],
          '购买来源' => <Widget>[
              field('购买来源', l['source'], (v) => l['source'] = v),
            ],
          '供应商' => <Widget>[
              field('供应商', l['supplier'], (v) => l['supplier'] = v),
            ],
          '购入费用' => <Widget>[
              field('单价 / ${options[0]}', l['price'], (v) => l['price'] = v,
                  keyboard: number),
              pair(
                  field('购入总额', l['paid'], (v) => l['paid'] = v,
                      keyboard: number),
                  currency('购入币种', l, 'currency')),
              pair(
                  field(
                      '购入量 / ${options[0]}', basisInput, (v) => basisInput = v,
                      keyboard: number),
                  field('使用次数', usesInput, (v) => usesInput = v,
                      keyboard: TextInputType.number)),
              const UiText('总额与单价选填一项。填写总额时，购入量留空按本次保存数量计算。', style: small),
            ],
          '备注' => <Widget>[
              field('备注', l['note'], (v) => l['note'] = v),
            ],
          _ => <Widget>[]
        });
    return Scaffold(
        bottomNavigationBar: SafeArea(
            top: false,
            child: Material(
                color: Theme.of(context).colorScheme.surface,
                child: Row(children: [
                  for (final item in <(String, IconData, VoidCallback)>[
                    (
                      p['category'] == '' ? '分类' : p['category'],
                      Icons.category_outlined,
                      category
                    ),
                    (
                      l['location'] == 0 ? '位置' : stock.path(l['location']),
                      Icons.place_outlined,
                      location
                    ),
                    (
                      tagsOf(l).isEmpty ? '标签' : '标签 ${tagsOf(l).length}',
                      Icons.sell_outlined,
                      tags
                    )
                  ])
                    Expanded(
                        child: TextButton(
                            onPressed: busy ? null : item.$3,
                            child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(item.$2, size: 17),
                                  const SizedBox(width: 4),
                                  Flexible(
                                      child: UiText(item.$1,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis))
                                ])))
                ]))),
        appBar: AppBar(
            title: UiText(widget.lot != null
                ? '编辑记录'
                : p['id'] == null
                    ? '添加记录'
                    : '新增批次'),
            actions: [whiteAction('保存', busy ? null : save)]),
        body: AbsorbPointer(
            absorbing: busy,
            child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                child: Column(
                    key: ValueKey(form),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final key in visible) module(key),
                      OutlinedButton.icon(
                          onPressed: () async {
                            final result = await showModalBottomSheet<
                                    Set<String>>(
                                context: context,
                                showDragHandle: true,
                                isScrollControlled: true,
                                useSafeArea: true,
                                builder: (c) {
                                  final active = Set<String>.of(visible);
                                  return StatefulBuilder(
                                      builder: (c, update) => SafeArea(
                                          child: SizedBox(
                                              height:
                                                  MediaQuery.sizeOf(c).height *
                                                      .68,
                                              child: Column(children: [
                                                const UiText('更多模块 · 仅本次',
                                                    style: bold),
                                                Expanded(
                                                    child: ListView(children: [
                                                  for (final k in allFields)
                                                    CheckboxListTile(
                                                        title: UiText(k),
                                                        value:
                                                            active.contains(k),
                                                        onChanged: stock
                                                                .entryFields(p[
                                                                    'category'])
                                                                .contains(k)
                                                            ? null
                                                            : (v) => update(() {
                                                                  if (v ==
                                                                      true) {
                                                                    active
                                                                        .add(k);
                                                                  } else {
                                                                    active
                                                                        .remove(
                                                                            k);
                                                                  }
                                                                }))
                                                ])),
                                                Row(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .spaceEvenly,
                                                    children: [
                                                      TextButton(
                                                          onPressed: () async {
                                                            await go(
                                                                c,
                                                                LayoutEditor(
                                                                    p['category'] ==
                                                                            ''
                                                                        ? '通用模板'
                                                                        : p[
                                                                            'category'],
                                                                    category: p[
                                                                        'category']));
                                                            if (c.mounted) {
                                                              Navigator.pop(
                                                                  c, temporary);
                                                            }
                                                          },
                                                          child: const UiText(
                                                              '设置常驻字段')),
                                                      FilledButton(
                                                          onPressed: () => Navigator.pop(
                                                              c,
                                                              active.difference(stock
                                                                  .entryFields(p[
                                                                      'category'])
                                                                  .toSet())),
                                                          child: const UiText(
                                                              '应用到本次'))
                                                    ])
                                              ]))));
                                });
                            if (result != null && mounted) {
                              setState(() {
                                adjustedModules = true;
                                final copy = Set<String>.of(result);
                                temporary
                                  ..clear()
                                  ..addAll(copy);
                              });
                            }
                          },
                          icon: const Icon(Icons.add),
                          label: const UiText('更多模块')),
                      const SizedBox(height: 22),
                      FilledButton(
                          onPressed: busy ? null : save,
                          child: const UiText('保存')),
                      if (widget.lot == null)
                        OutlinedButton(
                            onPressed: busy ? null : () => save(repeat: true),
                            child: const UiText('保存并继续')),
                      if (widget.lot == null)
                        TextButton(
                            onPressed: busy ? null : () => save(again: true),
                            child: const UiText('保存并继续扫码'))
                    ]))));
  }
}
