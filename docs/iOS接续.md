# 保质期管家 1.4.0 · Mac 接续说明

## 从 Windows 带走什么

复制本机 dist 下的 expiry-ios.bundle 和同名 .sha256 文件即可保留 main 分支及安卓 1.3.8 基线。包内含源码、工程、测试和脱敏记录。原始参考工程、手机数据库、个人备份、密钥、依赖缓存和生成的 APK 不入库。只需要代码时也可使用 expiry-1.4.0-source.zip。

1. 在 Mac 的文件所在目录运行 `shasum -a 256 -c expiry-ios.bundle.sha256`，应显示 OK。
2. 运行 `git clone -b main ./expiry-ios.bundle baozhiqi`。随后进入目录 `cd baozhiqi`，用 `git log -2 --oneline` 核对提交。
3. 准备 Flutter 3.24.5 和 Dart 3.5.4、Xcode 15 或以上及其命令行工具、iOS 15 以上 iPhone 模拟器、CocoaPods 和 Python 3。先用 `flutter doctor -v` 检查 iOS 工具链，首次可用 `flutter precache --ios` 缓存引擎。首次准备依赖可能需要开发机联网，应用不依赖在线服务。
4. 在仓库根目录运行 `bash tools/verify-ios.sh`。脚本先做配置核验、Flutter 分析和全部共享测试，安装 Pods 后检查工程语法、模拟器包、扩展和备用图标，再运行 4 个 XCTest 用例及无签名 Release 构建。默认优先已启动的 iPhone 模拟器，可用 SIMULATOR_UDID 环境变量指定。任一步失败立即停止，保存首条错误。没有运行过 Xcode 前，不把脚本存在视作构建通过。
5. 用 `open app/ios/Runner.xcworkspace` 打开工作区。Runner 与 ExpiryWidgets 选择同一签名团队。两者默认标识为 com.local.expiry、com.local.expiry.widgets，共用 group.com.local.expiry。若需变更，保持扩展标识为主标识加 .widgets，更新测试标识、两个 entitlements 和 Runner/StockTimeline.swift 中的 group，重新运行检查。在两个目标的 Signing & Capabilities 中确认 App Groups 与签名配置一致。不要提交个人证书、设备标识或机器路径。
6. 选 iPhone 运行 Runner，按[十项检查](第四阶段任务清单.md)验收。先使用无个人资料的测试环境。签名通过后才可在 app 目录执行 `flutter build ipa --release`。首次成功构建后检查并保留 Podfile.lock。日志和截图脱敏后放入 docs/验证/1.4.0。

## 核心复测

|路径|操作和判断|
|---|---|
|冷启动与升级|首次启动为空，不主动申请相机或通知权限。新增两批并附图，冷启动、覆盖升级后核对名称、封面、分份与流水。数据库位于 Application Support/Inventory，图片在其 images 子目录。容器路径改变后仅重定位符合命名规则且实际存在的照片。|
|录入、消耗与撤销|每盒 250 ml，录入 6 盒，消耗 100 ml 后应剩 5 盒未开封和 150 ml 已开封。撤销恢复 1500 ml。检查重复条码多批次选择、调拨、盘点、回收和统计。|
|相机和识图|使用同一实物 6942209666097 和本机图片做搜索、连续扫码。新增 1 盒后再次识别并取消，确认仅新增 250 ml 与一笔流水。拒绝授权、取消、无条码或切到后台不能改库存。检查相机旋转、照片封面和提示音。|
|日期、语言和图标|核对 2024-02-10 正月、次日初二，月末及开封到分钟。简中、繁中、英文切换后保留自定义名称。经典时钟和海蓝日历分别冷启动。检查英文 +1 box 及 2 boxes。|
|备份与恢复|从安卓测试环境导出 BZQ-7.1，存放在「我的 iPhone」，先预览再在隔离环境确认覆盖。核对 14 表、图片、流水及空间，重新导出回读。篡改或截断文件必须失败且库存不变。另测 UTF-8 BOM、GB18030 CSV 导入、选择器取消与导出。手动文件选择使用系统界面，请选择本机位置。|
|周期备份|启用每日或每周，验证首次、未到期、到期后再打开、立即备份和关闭。仅在启用或应用启动、回到前台时检查周期，后台不保证到点执行。写入临时文件后回读校验，成功才改名。文件在「我的 iPhone → 保质期管家 → Backups」，未加密，卸载前先另存。|
|桌面组件|添加中号今日库存、库存概览，核对当前空间、分份去重、归档与到期分钟，分别点击状态和批次，切空间后旧链接应提示失效。扩展读取最少字段的本地快照，不直接读取数据库。刷新时机由 WidgetKit 控制。当前 iOS 使用当前空间全量，未提供 Android 的按文件夹指定组件范围。|
|通知与日历|默认关闭。现有基础每日提醒只提示查看库存。授权、触发、取消和后台表现继续后置。高级分层通知与写入系统日历随第三阶段提醒需求处理。应用内库存日历可独立验收。|

## 已有证据

Windows 侧见[复核摘要](验证/1.4.0/verify.log)和[测试记录](测试与验收记录.md)。iOS 工程使用现有 sqflite 插件及 Apple 系统框架，没有新增第三方业务依赖。原生 XCTest 分别覆盖农历、CSV、组件计数与链接。签名、WidgetKit 刷新、真实相机、文件提供器等都必须由 Mac 或 iPhone 验证。
