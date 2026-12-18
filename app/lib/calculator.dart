part of 'main.dart';

class Calculator extends StatefulWidget {
  const Calculator({super.key});
  @override
  State<Calculator> createState() => _CalculatorState();
}

class _CalculatorState extends State<Calculator> {
  bool reverse = false, include = stock.inclusive, busy = false;
  String selected = today(), unit = '天', input = '30';
  RowData? result;
  Future<void> calculate() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await attempt(context, () async {
        final n = int.tryParse(input.trim()) ?? 0;
        require(n > 0, '请输入正整数期限');
        String start = selected;
        if (reverse) {
          final choices = reverseDates(selected, n, unit, include);
          final choice = choices.length == 1
              ? choices.single
              : await choose<String>(
                  context, '月末有多个可能的生产日', {for (final d in choices) d: d});
          if (choice == null) return;
          start = choice;
        }
        final end = productionExpiry(start, n, unit, include);
        final row = <String, dynamic>{
          'made': start,
          'original': end,
          'life': n,
          'lifeUnit': unit,
          'inclusive': include ? 1 : 0,
          'auto': 1
        };
        await stock.rememberCalc(row);
        if (mounted) setState(() => result = row);
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget item(RowData r) =>
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        UiText('${r["made"]} → ${r["original"]}', style: bold),
        UiText(
            '${r["life"]} ${r["lifeUnit"]} · ${r["inclusive"] == 1 ? "含生产当天" : "从次日计日"}',
            style: small),
        TextButton.icon(
            onPressed: () => go(context, EditPage(calculation: r)),
            icon: const Icon(Icons.add),
            label: const UiText('填入新记录'))
      ]));
  @override
  Widget build(BuildContext context) {
    void update(VoidCallback fn) => setState(() {
          result = null;
          fn();
        });
    final history = stock.calculations;
    return Scaffold(
        appBar: AppBar(title: const UiText('期限计算器')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Wrap(children: [
            chip('推算到期日', !reverse, () => update(() => reverse = false)),
            chip('反推生产日', reverse, () => update(() => reverse = true))
          ]),
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: UiText(reverse ? '到期日' : '生产日期'),
              subtitle: UiText(selected, style: bold),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: () async {
                final date = await showDatePicker(
                    context: context,
                    initialDate: DateTime.parse(selected),
                    firstDate: DateTime(1000),
                    lastDate: DateTime(9999, 12, 31));
                if (date != null && mounted) update(() => selected = day(date));
              }),
          pair(
              field('保质期', input, (v) => update(() => input = v),
                  keyboard: TextInputType.number),
              pick('单位', unit, const {'天': '天', '周': '周', '月': '月', '年': '年'},
                  (v) => update(() => unit = v)),
              first: 2),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const UiText('保质期含生产当天'),
              value: include,
              onChanged: (v) => update(() => include = v)),
          FilledButton(
              onPressed: busy ? null : calculate, child: const UiText('计算')),
          if (result != null) ...[heading('计算结果'), item(result!)],
          if (history.length > (result == null ? 0 : 1)) ...[
            heading('最近计算 · 最多保留 5 条'),
            for (final r in history.skip(result == null ? 0 : 1)) item(r)
          ]
        ]));
  }
}
