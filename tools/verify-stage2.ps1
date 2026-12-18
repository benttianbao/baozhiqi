param([switch]$BuildOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
$aapt = Join-Path $sdk 'build-tools\34.0.0\aapt.exe'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:CI = 'true'
$qa = 'com.local.expiry.qa'
function Assert-DeviceReady {
    if ((adb -d get-state) -ne 'device') { throw '请连接一台已授权的 USB 真机' }
    $policy = adb -d shell dumpsys window policy
    if ($policy -match 'mIsShowing=true|^\s+showing=true') { throw '手机锁屏，请在设备上解锁后再运行' }
    $existing = adb -d shell pm list packages $qa
    if ($LASTEXITCODE -ne 0 -or $existing) { throw '设备上已有同名测试包或无法读取状态，已停止以避免覆盖' }
}
function Assert-TestPackage([string]$path, [string]$expected) {
    $badging = & $aapt dump badging $path
    if ($LASTEXITCODE -ne 0 -or !($badging -match "^package: name='$([regex]::Escape($expected))'") -or
            $badging -match 'android\.permission\.INTERNET') { throw "测试包名或权限不符 $expected" }
}
if (!$BuildOnly) { Assert-DeviceReady }
Push-Location (Join-Path $root 'app\android')
try {
    $version = [regex]::Match((Get-Content -Raw ..\pubspec.yaml), '(?m)^version:\s*([0-9.]+)\+(\d+)\s*$')
    if (!$version.Success) { throw '无法读取版本' }
    .\gradlew.bat --offline -PexpiryDeviceTest "-PexpiryVersionName=$($version.Groups[1].Value)" "-PexpiryVersionCode=$($version.Groups[2].Value)" "-Ptarget-platform=android-arm64" "-Ptarget=test/phase_device.dart" -Pshrink=false :app:assembleRelease --console plain
    if ($LASTEXITCODE -ne 0) { throw '测试包构建失败' }
    $output = '..\build\device-checks\gradle\app\outputs\apk'
    $target = "$output\release\app-release.apk"
    Assert-TestPackage $target $qa
    if ($BuildOnly) { Write-Output 'PASS QA build'; return }
    Assert-DeviceReady
    adb -d install -t $target
    if ($LASTEXITCODE -ne 0) { throw '测试包安装未成功' }
    try {
        adb -d shell am start -W -n "$qa/com.local.expiry.MainActivity"
        if ($LASTEXITCODE -ne 0) { throw '测试包无法启动' }
        for ($i=0;$i -lt 90;$i++){
            Start-Sleep -Seconds 1
            $qaPid=adb -d shell pidof $qa
            if (!$qaPid) { throw '测试包进程已退出' }
            $lines=@(adb -d logcat -d --pid=$qaPid -s flutter:I | Select-String 'S2QA' | ForEach-Object { $_.Line -replace '^.*S2QA ','S2QA ' })
            if ($lines -match 'S2QA (FAIL|READY)') { break }
        }
        $lines | Write-Output
        if (!($lines -match '^S2QA READY') -or ($lines -match 'FAIL')) { throw '真机自检未通过' }
        foreach ($id in 1..24) {
            if (!($lines -match "^S2QA PASS $id$")) { throw "缺少 S2-$id" }
        }
    } finally {
        adb -d uninstall $qa
        if ($LASTEXITCODE -ne 0) { Write-Warning '未能移除本次安装的独立测试包' }
    }
} finally { Pop-Location }
