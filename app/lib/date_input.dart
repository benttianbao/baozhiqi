part of 'main.dart';

class DateDigits extends TextInputFormatter {
  const DateDigits();
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final raw = newValue.text;
    final digits = raw.replaceAll(RegExp('[^0-9]'), '');
    if (digits.length > 8) return oldValue;
    final caret = newValue.selection.extentOffset.clamp(0, raw.length);
    final before =
        raw.substring(0, caret).replaceAll(RegExp('[^0-9]'), '').length;
    final text = formatDateDigits(digits);
    return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(
            offset: (before + (before > 4 ? 1 : 0) + (before > 6 ? 1 : 0))
                .clamp(0, text.length)));
  }
}

Future<String?> inputDate(BuildContext c, String label, String initial) =>
    showModalBottomSheet<String>(
        context: c,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => _DatePanel(label, initial));

class _DatePanel extends StatefulWidget {
  final String label, initial;
  const _DatePanel(this.label, this.initial);
  @override
  State<_DatePanel> createState() => _DatePanelState();
}

class _DatePanelState extends State<_DatePanel> {
  late final controller = TextEditingController(text: widget.initial)
    ..selection =
        TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
  final focus = FocusNode();
  String? error;
  @override
  void dispose() {
    controller.dispose();
    focus.dispose();
    super.dispose();
  }

  void replace(String s) {
    controller.value = TextEditingValue(
        text: s, selection: TextSelection.collapsed(offset: s.length));
    setState(() => error = null);
    focus.requestFocus();
  }

  void finish() {
    final s = controller.text;
    try {
      if (s != '') validDay(s);
      Navigator.pop(context, s);
    } on FormatException {
      setState(() => error = '请补全有效日期，例如 2028-02-29');
    }
  }

  Future<void> calendar() async {
    DateTime start = DateTime.now();
    try {
      start = DateTime.parse(validDay(controller.text));
    } on FormatException {/* 未填完整时从今天打开 */}
    final d = await showDatePicker(
        context: context,
        initialDate: start,
        firstDate: DateTime(1000),
        lastDate: DateTime(9999, 12, 31));
    if (!mounted) return;
    if (d != null) {
      replace(day(d));
    } else {
      focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
          child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(children: [
                      Expanded(child: UiText(widget.label, style: bold)),
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const UiText('取消')),
                      TextButton(onPressed: finish, child: const UiText('确定'))
                    ]),
                    TextField(
                        controller: controller,
                        autofocus: true,
                        focusNode: focus,
                        keyboardType: TextInputType.number,
                        onSubmitted: (_) => finish(),
                        inputFormatters: const [DateDigits()],
                        onChanged: (_) {
                          if (error != null) setState(() => error = null);
                        },
                        decoration: InputDecoration(
                            hintText: 'YYYY-MM-DD',
                            errorText: error,
                            suffixIcon:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                  tooltip: ui('清空日期'),
                                  onPressed: () => replace(''),
                                  icon: const Icon(Icons.clear)),
                              IconButton(
                                  tooltip: ui('切换到日历'),
                                  onPressed: calendar,
                                  icon:
                                      const Icon(Icons.calendar_today_outlined))
                            ]))),
                    strip([
                      for (final k in stock.layout('日期快捷选项'))
                        TextButton(
                            onPressed: () => replace(inputShortcut(k, today())),
                            child: UiText(k))
                    ])
                  ]))));
}
