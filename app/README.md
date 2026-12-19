# 保质期管家 · Flutter 离线库存

## iOS

主程序在 ios/Runner，桌面扩展在 ios/ExpiryWidgets。请按 [Mac 接续说明](../docs/iOS接续.md)准备工具链并执行验证。应用最低 iOS 15.0，原生代码尚待 Mac 编译。

## Android

Flutter 3.24.5、Dart 3.5.4、JDK 17、Android SDK 34、AGP 8.5.2、Gradle 8.7。最低 Android 8.0。Flutter 安装目录可加入当前终端 PATH，不需要 Android Studio。首次构建需获取依赖，应用运行全程离线。

完整检查还需 Python 3。每次改动同步维护 Android 与 iOS，版本统一改 pubspec.yaml。Windows 脚本先验证 iOS 主程序、扩展版本来源和桥接接口。Mac 脚本额外验证编译产物、原生 XCTest 和隔离模拟器的 SQLite 回归。

在依赖已缓存且 Android 工程已初始化的环境，从项目根目录运行 `pwsh -File tools/verify.ps1 -Offline`。该命令使用离线 Pub 和 Gradle，按 pubspec.yaml 核对版本。仅核对现有构建产物可运行 `pwsh -File tools/verify.ps1 -InspectOnly`。

## 第三阶段真机检查

使用 `pwsh -File tools/verify-stage3.ps1 -BuildOnly` 构建独立 ARM64 测试包。使用 `pwsh -File tools/verify-stage3.ps1` 在已授权且没有同名 QA 包的手机上执行 57 组自检（56 组共用业务用例和 1 组 Android 农历校验），脚本只移除本次临时安装。真机和开发机复用 test/third_cases.dart，独立入口 test/third_device.dart 会校验应用目录。系统选择器、重启和真实时间跳变另行观察。样例库存和测试图片均未在交付入口引用。

需要接着验证界面、文件选择器和桌面组件时，首次安装使用 `pwsh -File tools/verify-stage3.ps1 -KeepInstalled`。此模式不自动移除独立包。仅构建时用 `-BuildOnly`，不访问手机。用 `pwsh -File tools/make-csv-fixtures.ps1` 生成两种编码的本机样表。

v6 升级至 v7 增加供应商与检索索引。完整备份格式 BZQ-7.1，兼容 4.1、5.1、6.1。目录授权、桌面组件编号与系统任务只保存在设备，不写入备份。Android 定期备份和 Dart 手动备份使用相同的表清单、长度与 SHA-256 块格式。若修改数据库版本或表结构，须同时核对 backup.dart、ScheduledBackup.java 和 BackupFile.java。实测步骤见[第四批续测](../docs/第三阶段实机续测.md)。

v5 升级至 v6 增加商品扩展资料、实际费用、使用次数和按日统计表。旧单价仍按基础单位计，购入总额留空。完整备份为 BZQ-6.1，包含 14 张表，兼容 BZQ-5.1 与 BZQ-4.1。旧文件缺少的每日统计不推测历史值。本批无新增依赖和权限。

v4 升级至 v5 在同一升级事务内增加归档时间、归档量、回收时间和回收前数量。回收时保留批次和图片引用，恢复时核对原有状态。启动、回到前台和跨日时检查 30 天保留期。备份格式为 BZQ-5.1，可读 BZQ-4.1。农历使用 Android 系统 ICU，本批没有新增依赖或权限。

如果在手机系统确认安装时中断，可在安装成功后运行 `pwsh -File tools/verify-stage3.ps1 -CheckInstalled`。该模式核对独立包的包名、版本、权限和已安装 APK 摘要，不重新构建或安装。通过校验后冷启动独立包，仅检查本次进程的日志。此模式保留测试包供后续手工界面检查，不操作正式应用。

数据库从 v3 升级至 v4 时由 sqflite 在升级事务里添加分份与时间字段。每份使用独立库存行，origin 关联同批，portionSize 为零的已开封旧记录仅有总量。旧版导出先读取 13 张业务表的一致快照，再逐张写入图片。新增 crypto 3.0.3 计算每块 SHA-256，用于识别损坏，不能证明文件来源。恢复前暂存新图并核对版本、字段及引用，所有业务表同事务替换。仅提交成功后移除旧图。Android 系统文件选择器仅用于读写用户选择的本地文件。

## 第二阶段真机检查

用 `pwsh -File tools/verify-stage2.ps1 -BuildOnly` 离线生成独立 ARM64 测试包。用 `pwsh -File tools/verify-stage2.ps1` 在一台已授权、已解锁且无同名测试包的 ARM64 真机上安装并执行。脚本检查包名和联网权限，完成后卸载本次安装的测试包。系统可能要求机主在手机端允许安装。

测试入口为 test/phase_device.dart。仅独立测试包使用临时数据库和演示库存，每个任务都核对库存与流水。测试包启动完成后可在单独手工安装时继续点按，自动脚本只核对 24 项业务自检。摄像头对准实物、扫码返回、重复识别和实际界面操作另行验收。正式入口 lib/main.dart 不引用测试目录。

## 第一阶段独立真机检查

1. 先运行完整离线验证。用 `pwsh -File tools/verify-device.ps1 -BuildOnly` 生成独立测试包，检查包名和权限。测试包使用 com.local.expiry.qa 和 com.local.expiry.qa.test，构建产物在 build/device-checks/gradle 下。
2. 一台已授权的 USB 手机解锁后，运行 `pwsh -File tools/verify-device.ps1`。检测到锁屏或同名测试包会停止。仅在安装时按系统提示操作。脚本会卸载本次新装的两个测试包，保留正式应用。
3. 测试使用独立目录与合成样片，检查压缩旋转、移除副本、无效输入、重复读取 EAN-13、无到期记录静默、测试通知、定时汇总、当日去重与关闭排程。收不到通知时检查实际权限。Android 13 以上全新安装默认可能走拒绝分支，该分支不能证明授权后可送达。
4. 该检查直接调用开机接收器并等待系统闹钟，不能代替设备重启。系统相机、相册、商品实扫、权限弹窗和断网回归另见[验收记录](../docs/测试与验收记录.md)。

APK 位于 build/app/outputs/flutter-apk/app-release.apk。仅供自用实机验证，采用本机调试证书签名，后续覆盖安装需要保留同一签名。没有附带任何私钥。

## 工程地图

|路径|职责|
|---|---|
|lib/domain.dart|日期、区间规则、定点数量、匹配和扣减推荐|
|lib/database.dart|SQLite 表和升级|
|lib/card_data.dart、cards.dart|卡片数量、到期状态、进度、字段与扣减偏好|
|lib/costs.dart|标价、购入价、定点金额计算、计次与分币种估值|
|lib/stat_data.dart、stats_page.dart|库存观测、按周流水、分类汇总与明细|
|lib/retention.dart、archive_page.dart|归档、回收、还原和过期清理|
|lib/calendar_data.dart、calendar_page.dart|月历、事件和月度活动 CSV|
|lib/calculator.dart|期限正反推、历史记录与回填|
|lib/backup.dart|业务表快照、逐块校验、图片暂存与事务恢复|
|lib/inventory.dart、organization.dart、operations.dart|事务、流水、撤销、空间、目录、调拨、批量、盘点与安全库存|
|lib/manage.dart、workflows.dart、audit.dart|管理、筛选、扫码、历史、总览与盘点页面|
|lib/main.dart、home.dart、edit.dart、details.dart、settings.dart|中文界面、列表、录入、操作与设置|
|android/app/src/main/java/com/local/expiry|设备能力与本地通知|
|android/app/src/test|JUnit 4.13.2 本地单元测试，验证图片、条码与提醒逻辑，仅在测试时使用|
|android/app/src/androidTest|独立测试包的设备检查，不写入正式应用数据|
|test|规则、数据库及界面自动化测试|

验收条件、测试证据和仍需实测的场景见上级 docs。
