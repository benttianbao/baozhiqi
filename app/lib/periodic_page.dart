part of 'main.dart';

class PeriodicPage extends StatefulWidget {
  const PeriodicPage({super.key});
  @override
  State<PeriodicPage> createState() => _PeriodicState();
}

class _PeriodicState extends State<PeriodicPage> {
  RowData? status;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    await attempt(context, () async {
      final data =
          await device.invokeMapMethod<String, dynamic>('periodicStatus');
      if (mounted) {
        setState(() => status = data);
      }
    });
  }

  Future<void> change(int? days) async {
    if (busy) {
      return;
    }
    setState(() => busy = true);
    try {
      await attempt(context, () async {
        var ok = days == null
            ? Platform.isIOS
                ? await checkIosBackup(force: true)
                : await device.invokeMethod<bool>('periodicNow')
            : await device
                .invokeMethod<bool>('periodicConfigure', {'days': days});
        if (Platform.isIOS && ok == true && days != null && days > 0) {
          ok = await checkIosBackup();
        }
        if (!mounted || ok == null) {
          return;
        }
        message(
            context,
            ok
                ? (days == null
                    ? '文件已保存并通过回读校验'
                    : days == 0
                        ? '已关闭定期备份'
                        : '已安排定期备份')
                : '备份未完成，请检查目录或稍后重试');
      });
    } finally {
      if (mounted) {
        await refresh();
      }
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = status?['days'] ?? 0;
    final int last = status?['last'] ?? 0;
    final enabled = days != 0;
    return PopScope(
        canPop: !busy,
        child: Scaffold(
            appBar: AppBar(title: const UiText('定期备份')),
            body: SafeArea(
                child: ListView(padding: const EdgeInsets.all(16), children: [
              if (status == null)
                TextButton(onPressed: refresh, child: const UiText('重新读取任务状态'))
              else ...[
                panel(Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      UiText(
                          !enabled
                              ? '定期备份已关闭'
                              : days == 1
                                  ? '每天备份'
                                  : '每周备份',
                          style: bold),
                      if (enabled) ...[
                        Text('${ui("本机目录")} · ${status!["folder"]}'),
                        UiText(last == 0
                            ? '尚未成功备份'
                            : '上次校验通过 · ${DateTime.fromMillisecondsSinceEpoch(last).toString().substring(0, 16)}'),
                        if (status!['valid'] != true ||
                            status!['scheduled'] != true)
                          UiText(
                              Platform.isIOS
                                  ? '本机备份目录不可用，请检查文件应用中的同名文件和剩余空间。'
                                  : '目录授权或系统任务已失效，请重新选择目录。',
                              style: const TextStyle(color: Colors.red)),
                        if (status!['error'] != '')
                          UiText(status!['error'],
                              style: const TextStyle(color: Colors.red)),
                      ]
                    ])),
                if (Platform.isIOS)
                  const UiText(
                      '到期后首次打开应用时备份。文件保存在我的 iPhone 的保质期管家 Backups 目录。备份未加密，卸载前请导出。',
                      style: small)
                else
                  const UiText(
                      '选择周期后，请授权一个专用本机目录。备份包含所有空间、流水、图片与偏好，文件未加密。每次新建文件，旧文件需自行管理。系统节电策略可能延迟任务，关闭后保留已保存文件。',
                      style: small),
                if (busy) const LinearProgressIndicator(),
                for (final k in [1, 7])
                  OutlinedButton(
                      onPressed: busy ? null : () => change(k),
                      child: UiText(Platform.isIOS
                          ? (k == 1 ? '每天' : '每周')
                          : k == 1
                              ? '每天 · 选择目录'
                              : '每周 · 选择目录')),
                if (enabled) ...[
                  FilledButton(
                      onPressed: busy ? null : () => change(null),
                      child: const UiText('立即备份到此目录')),
                  TextButton(
                      onPressed: busy ? null : () => change(0),
                      child: UiText(Platform.isIOS ? '关闭定期备份' : '关闭并释放目录授权'))
                ]
              ]
            ]))));
  }
}
