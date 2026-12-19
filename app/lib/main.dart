import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sqflite/sqflite.dart';
import 'database.dart';
import 'translations.dart';
import 'backup.dart';
import 'calendar_data.dart';
import 'domain.dart';
import 'costs.dart';
import 'inventory.dart';
import 'stock_csv.dart';

part 'home.dart';
part 'strings.dart';
part 'launcher.dart';
part 'ios_support.dart';
part 'stock_widgets.dart';
part 'csv_page.dart';
part 'navigation.dart';
part 'customize.dart';
part 'date_input.dart';
part 'details.dart';
part 'edit.dart';
part 'settings.dart';
part 'periodic_page.dart';
part 'manage.dart';
part 'workflows.dart';
part 'audit.dart';
part 'cards.dart';
part 'archive_page.dart';
part 'calendar_page.dart';
part 'calculator.dart';
part 'stats_page.dart';

const device = MethodChannel('expiry/device');
const green = Color(0xff2e7d32),
    paper = Color(0xfff4f7f4),
    muted = Color(0xff788694);
const colors = {
  '正常': green,
  '已过期': Color(0xffc62828),
  '临期': Color(0xffe96b00),
  '无到期日': Color(0xff76838c),
  '已归档': Color(0xff697278)
};
const small = TextStyle(fontSize: 13, height: 1.5);
const bold = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
const number = TextInputType.numberWithOptions(decimal: true);
late Inventory stock;
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final config = (await device.invokeMapMethod<String, dynamic>('settings'))!;
    final root =
        Platform.isIOS ? config['store'] as String : await getDatabasesPath();
    stock = Inventory(await openStore(databaseFactory, '$root/expiry.db',
        lead: config['lead']));
    if (Platform.isIOS) {
      await relocateImages(stock.db, Directory(config['images'] as String));
    }
    await stock.load();
    await cleanRetiredImages();
    if (!Platform.isIOS) await device.invokeMethod('schedule', config);
    runApp(const ExpiryApp());
  } catch (e) {
    runApp(MaterialApp(
        home: Scaffold(
            body: SafeArea(
                child: Center(
                    child: Padding(
                        padding: const EdgeInsets.all(24),
                        child:
                            Text('无法启动保质期管家，请勿清除应用数据。请检查可用空间后重新打开。\n$e')))))));
  }
}

class ExpiryApp extends StatelessWidget {
  const ExpiryApp({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: stock,
      builder: (context, _) {
        final color = const {
          '绿色': green,
          '青色': Color(0xff00695c),
          '蓝色': Colors.indigo,
          '紫色': Colors.deepPurple,
          '橙色': Color(0xffb44905),
          '玫红': Color(0xffa52b68)
        }[stock.option('主题色')]!;
        ThemeData appearance(bool dark) => ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
                seedColor: color,
                brightness: dark ? Brightness.dark : Brightness.light,
                primary: dark ? null : color,
                surface: dark ? const Color(0xff202522) : Colors.white),
            scaffoldBackgroundColor: dark ? const Color(0xff111512) : paper,
            dividerColor: dark ? Colors.white24 : const Color(0xffe3e9e3),
            appBarTheme: AppBarTheme(
                backgroundColor: color,
                foregroundColor: Colors.white,
                centerTitle: false,
                scrolledUnderElevation: 0,
                titleTextStyle: const TextStyle(
                    fontFamily: 'Roboto',
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700)),
            floatingActionButtonTheme: const FloatingActionButtonThemeData(
                backgroundColor: green,
                foregroundColor: Colors.white,
                shape: CircleBorder()),
            inputDecorationTheme: dark
                ? const InputDecorationTheme(
                    floatingLabelBehavior: FloatingLabelBehavior.always)
                : const InputDecorationTheme(
                    labelStyle: small,
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    hintStyle:
                        TextStyle(color: Color(0xff98a3ad), fontSize: 14),
                    enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Color(0xffdfe5df)))),
            filledButtonTheme: FilledButtonThemeData(
                style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 46),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)))));
        return MaterialApp(
            builder: (c, child) {
              final scale =
                  const {'标准': 1.0, '大': 1.15, '特大': 1.3}[stock.option('字号')];
              final page = scale == null
                  ? child!
                  : MediaQuery(
                      data: MediaQuery.of(c)
                          .copyWith(textScaler: TextScaler.linear(scale)),
                      child: child!);
              return Theme.of(c).platform == TargetPlatform.iOS
                  ? SafeArea(top: false, bottom: false, child: page)
                  : page;
            },
            debugShowCheckedModeBanner: false,
            title: ui('保质期管家'),
            locale: localeFor(stock.option('语言')),
            supportedLocales: [
              for (final lang in optionLists['语言']!) localeFor(lang)
            ],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            themeMode: const {
              '跟随系统': ThemeMode.system,
              '浅色': ThemeMode.light,
              '深色': ThemeMode.dark
            }[stock.option('显示模式')],
            theme: appearance(false),
            darkTheme: appearance(true),
            home: const Home());
      });
}

Future<T?> go<T>(BuildContext context, Widget page) =>
    Navigator.push<T>(context, MaterialPageRoute(builder: (_) => page));
void message(BuildContext context, String s) {
  if (context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: UiText(s)));
  }
}

String friendly(Object e) => e is FormatException
    ? e.message
    : e is PlatformException
        ? e.message ?? '设备操作失败'
        : '操作未完成，请检查输入和可用空间';
Future<bool> attempt(BuildContext context, Future<void> Function() fn) async {
  try {
    await fn();
    return true;
  } catch (e) {
    if (context.mounted) message(context, friendly(e));
    return false;
  }
}

Future<bool> confirm(BuildContext context, String title, String body,
        {String yes = '确定'}) async =>
    await showDialog<bool>(
        context: context,
        builder: (c) =>
            AlertDialog(title: UiText(title), content: UiText(body), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c), child: const UiText('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(c, true), child: UiText(yes))
            ])) ??
    false;
Future<T?> choose<T>(BuildContext context, String title, Map<T, String> options,
        {bool rawTitle = false}) =>
    showModalBottomSheet<T>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (c) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
              Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: rawTitle
                      ? Text(title, style: bold)
                      : UiText(title, style: bold)),
              for (final e in options.entries)
                ListTile(
                    title: e.key is Map ? Text(e.value) : UiText(e.value),
                    onTap: () => Navigator.pop(c, e.key))
            ])));
Widget field(String label, String value, ValueChanged<String> changed,
        {String? hint,
        TextInputType? keyboard,
        Widget? suffix,
        ValueChanged<String>? submitted,
        bool locked = false,
        Key? key}) =>
    TextFormField(
        key: key,
        initialValue: value,
        enabled: !locked,
        onChanged: changed,
        onFieldSubmitted: submitted,
        keyboardType: keyboard,
        decoration: InputDecoration(
            labelText: ui(label),
            hintText: hint == null ? null : ui(hint),
            suffixIcon: suffix));
Widget pick<T>(String title, T value, Map<T, String> options,
        ValueChanged<T> changed) =>
    DropdownButtonFormField<T>(
        value: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: ui(title)),
        items: [
          for (final e in options.entries)
            DropdownMenuItem(
                value: e.key,
                child: UiText(e.value, overflow: TextOverflow.ellipsis))
        ],
        onChanged: (v) {
          if (v != null) changed(v);
        });
Widget pair(Widget a, Widget b, {int first = 1, int last = 1}) =>
    Row(children: [
      Expanded(flex: first, child: a),
      const SizedBox(width: 12),
      Expanded(flex: last, child: b)
    ]);
Widget heading(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 17, 2, 8),
    child: UiText(s,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)));
Widget panel(Widget child,
        {Color accent = const Color(0xffdce4dc),
        VoidCallback? onTap,
        VoidCallback? onLongPress}) =>
    Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Material(
            clipBehavior: Clip.antiAlias,
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(10)),
            child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 11, vertical: 12),
                    decoration: BoxDecoration(
                        border:
                            Border(left: BorderSide(width: 4, color: accent))),
                    child: child))));
Widget pill(String s, [Color? color]) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
        color: color ?? colors[s], borderRadius: BorderRadius.circular(18)),
    child:
        UiText(s, style: const TextStyle(color: Colors.white, fontSize: 12)));
Widget chip(String s, bool selected, VoidCallback fn) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
        showCheckmark: false,
        label: Row(mainAxisSize: MainAxisSize.min, children: [
          UiText(s.replaceFirst(' ▾', ''),
              style: TextStyle(
                  fontSize: 13,
                  color: selected ? green : null,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal)),
          if (s.endsWith(' ▾')) const Icon(Icons.arrow_drop_down, size: 17)
        ]),
        visualDensity: VisualDensity.compact,
        selected: selected,
        selectedColor: const Color(0xffe9f5e9),
        side: BorderSide(color: selected ? green : const Color(0xffdce3dc)),
        shape: const StadiumBorder(),
        onSelected: (_) => fn()));
Widget strip(List<Widget> children) => SingleChildScrollView(
    scrollDirection: Axis.horizontal, child: Row(children: children));
Widget metric(String value, String label, [VoidCallback? tap]) => Expanded(
    child: InkWell(
        onTap: tap,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FittedBox(
                  fit: BoxFit.scaleDown,
                  child: UiText(value,
                      style: const TextStyle(
                          fontSize: 23,
                          color: Colors.white,
                          fontWeight: FontWeight.w700))),
              FittedBox(
                  fit: BoxFit.scaleDown,
                  child: UiText(label,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12)))
            ]))));
Widget photo(String path, {double size = 52}) => ClipRRect(
    borderRadius: BorderRadius.circular(7),
    child: Image.file(File(path),
        width: size,
        height: size,
        cacheWidth: size.isFinite ? (size * 3).round() : 1200,
        fit: BoxFit.cover,
        errorBuilder: (_, a, b) =>
            const Icon(Icons.broken_image_outlined, color: muted)));
List<String> photos(RowData p) => List<String>.from(jsonDecode(p['photos']));
String remain(RowData l) {
  if (l['expiry'] == '') return '未设置到期日';
  if ((l['expiryTime'] ?? '') != '') {
    return '${displayDate(l)} · ${stateOf(l, stock.now)}';
  }
  final n = days(stock.now, l['expiry']);
  return n < 0
      ? '已过期 ${-n} 天'
      : n == 0
          ? '今天到期'
          : '剩 $n 天';
}

String joinInfo(Iterable<dynamic> parts) =>
    parts.where((s) => s != null && s != '').join(' · ');
String info(RowData p) => joinInfo([p['brand'], p['spec'], p['category']]);
String pretty(String s) => s == '' ? '未设置' : s;
Widget whiteAction(String title, VoidCallback? onTap) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(foregroundColor: Colors.white),
    child: UiText(title));
