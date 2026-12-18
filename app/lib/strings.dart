part of 'main.dart';

Locale localeFor(String language) => switch (language) {
      'English' => const Locale('en'),
      '繁體中文' => const Locale.fromSubtags(
          languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'),
      _ => const Locale('zh', 'CN'),
    };

final _words = RegExp(r'[\u4e00-\u9fff]+');
const _singular = {
  'batches': 'batch',
  'days': 'day',
  'hours': 'hour',
  'weeks': 'week',
  'months': 'month',
  'years': 'year',
  'boxes': 'box',
  'cups': 'cup',
  'bottles': 'bottle',
  'bags': 'bag',
  'packs': 'pack',
  'pcs': 'pc',
  'products': 'product',
  'records': 'record',
  'entries': 'entry',
  'portions': 'portion',
  'events': 'event',
  'items': 'item',
  'columns': 'column',
  'photos': 'photo',
  'spaces': 'space'
};
final _one = RegExp(r'(^|[^\d.])1 ([a-z]+)\b');
String translated(String label, String language) {
  final english = language == 'English';
  if (!english && language != '繁體中文') return label;
  final value = label.replaceAllMapped(_words, (m) {
    final item = phrases[m[0]];
    if (item == null) return m[0]!;
    if (!english) return item.$2;
    final space = m.start > 0 && RegExp('[0-9]').hasMatch(label[m.start - 1]);
    return space ? ' ${item.$1}' : item.$1;
  });
  if (!english) return value;
  return value
      .replaceAllMapped(_one, (m) => '${m[1]}1 ${_singular[m[2]] ?? m[2]}')
      .replaceAll('，', ', ')
      .replaceAll('。', '. ')
      .replaceAll('？', '?')
      .replaceAll('、', ', ')
      .replaceAll('（', ' (')
      .replaceAll('）', ')')
      .replaceAll('｜', ' | ')
      .replaceAll('＋', '+')
      .trimRight();
}

String ui(String label) => translated(label, stock.option('语言'));

/// 仅用于界面文案。商品名、路径等用户内容直接使用 Text。
class UiText extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final TextOverflow? overflow;
  final int? maxLines;
  const UiText(this.data,
      {this.style, this.textAlign, this.overflow, this.maxLines, super.key});
  @override
  Widget build(BuildContext context) {
    // 即使 const 标签也会在语言变更时重建。
    Localizations.maybeLocaleOf(context);
    return Text(ui(data),
        style: style,
        textAlign: textAlign,
        overflow: overflow,
        maxLines: maxLines);
  }
}
