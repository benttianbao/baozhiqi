param([switch]$BuildOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
$aapt = Join-Path $sdk 'build-tools\34.0.0\aapt.exe'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:CI = 'true'
$qa = 'com.local.expiry.qa'
$runner = "$qa.test"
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
    .\gradlew.bat --offline -PexpiryDeviceTest "-PexpiryVersionName=$($version.Groups[1].Value)" "-PexpiryVersionCode=$($version.Groups[2].Value)" "-Ptarget-platform=android-arm,android-arm64,android-x64" -Pshrink=false :app:assembleRelease :app:assembleReleaseAndroidTest --console plain
    if ($LASTEXITCODE -ne 0) { throw '测试包构建失败' }
    $output = '..\build\device-checks\gradle\app\outputs\apk'
    $target = "$output\release\app-release.apk"
    $test = "$output\androidTest\release\app-release-androidTest.apk"
    Assert-TestPackage $target $qa
    Assert-TestPackage $test $runner
    if ($BuildOnly) { Write-Output 'PASS QA packages (build only)'; return }
    Assert-DeviceReady
    $installed = @()
    try {
        foreach ($item in @(@($target,$qa), @($test,$runner))) {
            adb -d install -t $item[0]
            if ($LASTEXITCODE -ne 0) { throw "安装失败 $($item[1])" }
            $installed = @($item[1]) + $installed
        }
        $result = adb -d shell am instrument -w "$runner/com.local.expiry.DeviceChecks"
        $result | Write-Output
        if ($LASTEXITCODE -ne 0 -or !($result -match '^INSTRUMENTATION_CODE: -1')) { throw '真机测试未通过' }
        if (!($result -match 'same_day_suppressed=PASS')) {
            throw '未获通知权限，定时汇总及同日去重仍待验证'
        }
    } finally {
        foreach ($package in $installed) {
            adb -d uninstall $package
            if ($LASTEXITCODE -ne 0) { Write-Warning "未能移除本次新增的测试包 $package" }
        }
    }
} finally { Pop-Location }
