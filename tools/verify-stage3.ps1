param([switch]$BuildOnly, [switch]$CheckInstalled, [switch]$KeepInstalled)
if ($KeepInstalled -and ($BuildOnly -or $CheckInstalled)) { throw '仅在新安装并保留独立测试包时使用 KeepInstalled' }
if ($BuildOnly -and $CheckInstalled) { throw '构建和续测不能同时使用' }
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
$aapt = Join-Path $sdk 'build-tools\34.0.0\aapt.exe'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:CI = 'true'
$qa = 'com.local.expiry.qa'
function Assert-DeviceReady([switch]$Installed) {
    if ((adb -d get-state) -ne 'device') { throw '请连接一台已授权的 USB 真机' }
    $policy = adb -d shell dumpsys window policy
    if ($policy -match 'mIsShowing=true|^\s+showing=true') { throw '手机锁屏，请在设备上解锁后再运行' }
    if ($Installed) { return }
    $existing = adb -d shell pm list packages $qa
    if ($LASTEXITCODE -ne 0 -or $existing) { throw '设备上已有同名测试包或无法读取状态，已停止以避免覆盖' }
}
function Assert-TestPackage([string]$path, [string]$expected, [string]$name, [string]$code) {
    $badging = & $aapt dump badging $path
    if ($LASTEXITCODE -ne 0 -or !($badging -match "^package: name='$([regex]::Escape($expected))' versionCode='$code' versionName='$([regex]::Escape($name))'") -or
            $badging -match 'android\.permission\.INTERNET') { throw "测试包名或权限不符 $expected" }
}
function Assert-InstalledQa([string]$target) {
    $apk = (adb -d shell pm path $qa | Select-Object -First 1) -replace '^package:',''
    if (!$apk -or $apk -notmatch '^/data/app/(?:[A-Za-z0-9~_+=-]+/)?com\.local\.expiry\.qa-[A-Za-z0-9_+=-]+/base\.apk$') { throw '未找到独立测试包，或路径不是预期格式' }
    $result = adb -d shell sha256sum $apk
    if ($LASTEXITCODE -ne 0 -or !$result -or ($result -split '\s+')[0] -ne (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash) { throw '已装测试包和当前构建不一致，停止操作' }
}
if (!$BuildOnly) { Assert-DeviceReady -Installed:$CheckInstalled }
Push-Location (Join-Path $root 'app\android')
try {
    $version = [regex]::Match((Get-Content -Raw ..\pubspec.yaml), '(?m)^version:\s*([0-9.]+)\+(\d+)\s*$')
    if (!$version.Success) { throw '无法读取版本' }
    if (!$CheckInstalled) {
        .\gradlew.bat --offline --project-cache-dir '../build/device-checks/project-cache' -PexpiryDeviceTest "-PexpiryVersionName=$($version.Groups[1].Value)" "-PexpiryVersionCode=$($version.Groups[2].Value)" "-Ptarget-platform=android-arm64" "-Ptarget=test/third_device.dart" -Pshrink=false :app:assembleRelease --console plain
        if ($LASTEXITCODE -ne 0) { throw '测试包构建失败' }
    }
    $output = '..\build\device-checks\gradle\app\outputs\apk'
    $target = "$output\release\app-release.apk"
    Assert-TestPackage $target $qa $version.Groups[1].Value $version.Groups[2].Value
    if ($BuildOnly) { Write-Output 'PASS QA build'; return }
    if (!$CheckInstalled) {
        Assert-DeviceReady
        adb -d install -t $target
        if ($LASTEXITCODE -ne 0) { throw '测试包安装未成功' }
    }
    Assert-InstalledQa $target
    try {
        $since = (adb -d shell date '+%s').Trim()
        if ($since -notmatch '^\d{10}$') { throw '无法取得设备时间' }
        adb -d shell am start -S -W -n "$qa/com.local.expiry.MainActivity"
        if ($LASTEXITCODE -ne 0) { throw '测试包无法启动' }
        for ($i=0;$i -lt 90;$i++){
            Start-Sleep -Seconds 1
            $qaPid=adb -d shell pidof $qa
            if (!$qaPid) { throw '测试包进程已退出' }
            $lines=@(adb -d logcat -d -T "$since.000" --pid=$qaPid -s flutter:I | Select-String 'S3QA' | ForEach-Object { $_.Line -replace '^.*S3QA ','S3QA ' })
            if ($lines -match '^S3QA (FAIL|READY)(\s|$)') { break }
        }
        $lines | Write-Output
        foreach ($id in 'language','barcodeFlow') {
            if (!($lines -match "^S3QA PASS $id$")) { throw "缺少 S3-$id" }
        }
        if (!($lines -match '^S3QA PASS csvOpened$')) { throw '缺少 S3-csvOpened 开封时刻往返检查' }
        if (!($lines -match '^S3QA READY') -or ($lines -match '^S3QA FAIL(\s|$)')) { throw '真机自检未通过' }
        foreach ($id in 'upgrade','rollback','portions','allocate','atomic','clock','cards','priority','backup','damaged','restoreFailure','archive','bin','retention','shared','binRollback','archiveUpgrade','archiveRollback','binBackup','events','month','calc','legacyBackup','costUpgrade','costRollback','costBackup','costOldBackup','costSplit','costCurrencies','costFail','summary','snapshot','flow','statsRange','sales','entryUpgrade','entryRollback','nav','prefs','templates','dateInput','scanPref','maintenance','oldSix','csvLegacy','csvMap','csvRows','csvAtomic','csvRound','csvScope','csvReject','csvPaths','prefsRestore','lunar') {
            if (!($lines -match "^S3QA PASS $id$")) { throw "缺少 S3-$id" }
        }
    } finally {
        if (!$CheckInstalled -and !$KeepInstalled) {
            Assert-InstalledQa $target
            adb -d uninstall $qa
            if ($LASTEXITCODE -ne 0) { Write-Warning '未能移除本次安装的独立测试包' }
        }
    }
} finally { Pop-Location }
