part of 'main.dart';

class LauncherTile extends StatefulWidget {
  const LauncherTile({super.key});
  @override
  State<LauncherTile> createState() => _LauncherState();
}

class _LauncherState extends State<LauncherTile> {
  String? active;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final value = await device.invokeMethod<String>('launcherIcon');
      if (mounted) setState(() => active = value);
    } on PlatformException {
      if (mounted) setState(() => active = null);
    }
  }

  Future<void> change() async {
    if (busy) return;
    final value =
        await choose(context, '应用图标', {'经典时钟': '经典时钟', '海蓝日历': '海蓝日历'});
    if (!mounted || value == null || value == active) return;
    setState(() => busy = true);
    try {
      await attempt(context, () async {
        final selected =
            await device.invokeMethod<String>('changeIcon', {'name': value});
        require(selected == value, '无法切换图标');
        if (!mounted) return;
        setState(() => active = selected);
        message(context, '图标已切换，桌面刷新可能稍有延迟');
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
      title: const UiText('应用图标'),
      subtitle: UiText(active ?? '点击选择'),
      trailing: Icon(active == '海蓝日历' ? Icons.calendar_month : Icons.schedule,
          color: active == '海蓝日历' ? Colors.blue : green),
      onTap: busy ? null : change);
}
