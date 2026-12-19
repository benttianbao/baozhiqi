param([switch]$InspectOnly, [switch]$Offline)
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$cache = Join-Path $env:TEMP 'baozhiqi-flutter3245\flutter\bin'
if ((Test-Path "$cache\flutter.bat") -and !(Get-Command flutter.bat -ErrorAction SilentlyContinue)) {
    $env:Path = "$cache;$env:Path"
}
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:CI = 'true'
function Assert-BuildStep([string]$label) {
    if ($LASTEXITCODE -ne 0) { throw "$label failed ($LASTEXITCODE)" }
}
Push-Location (Join-Path $project 'app')
try {
    $release = [regex]::Match((Get-Content -Raw pubspec.yaml), '(?m)^version:\s*([0-9.]+)\+(\d+)\s*$')
    if (!$release.Success) { throw 'Invalid version in pubspec.yaml' }
    $name = $release.Groups[1].Value
    $code = $release.Groups[2].Value
    if (!$InspectOnly) {
        python (Join-Path $PSScriptRoot 'check-ios.py')
        Assert-BuildStep 'iOS version, channels, assets and widget extension'
        python (Join-Path $PSScriptRoot 'test-ios-tools.py')
        Assert-BuildStep 'iOS verification fixtures'
        python (Join-Path $PSScriptRoot 'test-local-backup.py')
        Assert-BuildStep 'backup integrity fixtures'
        python (Join-Path $PSScriptRoot 'test-qa-period.py')
        Assert-BuildStep 'periodic backup evidence fixtures'
        if ($Offline) { flutter.bat pub get --offline } else { flutter.bat pub get }
        Assert-BuildStep 'dependencies'
        dart.bat format --output=none --set-exit-if-changed lib test
        Assert-BuildStep 'format'
        flutter.bat analyze --no-pub
        Assert-BuildStep 'analyze'
        flutter.bat test --no-pub --concurrency=1 -r expanded
        Assert-BuildStep 'test'
        if (!$Offline) {
            flutter.bat build apk --release --no-pub --no-shrink
            Assert-BuildStep 'APK'
        }
        Push-Location android
        try {
            if ($Offline) {
                .\gradlew.bat --offline --project-cache-dir '../build/verify-project-cache' "-PexpiryVersionName=$name" "-PexpiryVersionCode=$code" "-Ptarget-platform=android-arm,android-arm64,android-x64" -Pshrink=false -Ptree-shake-icons=true :app:testReleaseUnitTest :app:assembleRelease :app:lintRelease --console plain
            } else {
                .\gradlew.bat --project-cache-dir '../build/verify-project-cache' :app:testReleaseUnitTest :app:lintRelease --console plain
            }
            Assert-BuildStep 'Android tests, build and lint'
        } finally { Pop-Location }
    }
    $apk = (Resolve-Path 'build\app\outputs\flutter-apk\app-release.apk').Path
    $sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
    $tools = Join-Path $sdk 'build-tools\34.0.0'
    $manifest = & "$tools\aapt.exe" dump badging $apk
    Assert-BuildStep 'manifest'
    $manifest | Select-String '^package:|^launchable-activity:|^sdkVersion:|^uses-permission|^native-code'
    if (!($manifest -match "^package: name='com\.local\.expiry'")) { throw 'Wrong package' }
    # badging 不列出 activity-alias，直接检查 APK 内已合并的两个桌面入口。
    $tree = (& "$tools\aapt.exe" dump xmltree $apk AndroidManifest.xml) -join "`n"
    Assert-BuildStep 'launcher manifest'
    $aliases = @($tree -split '(?m)^      E: ' | Where-Object { $_ -match '^activity-alias ' })
    if ($aliases.Count -ne 2 -or ([regex]::Matches($tree, '="android.intent.category.LAUNCHER"')).Count -ne 2) { throw 'Expected two launcher aliases' }
    foreach ($icon in 'ClassicLauncher','OceanLauncher') {
        $alias = @($aliases | Where-Object { $_.Contains("=`"com.local.expiry.$icon`"") })
        if ($alias.Count -ne 1 -or $alias[0] -notmatch 'android:targetActivity.*="com\.local\.expiry\.MainActivity"' -or
            $alias[0] -notmatch 'android:exported.*0xffffffff' -or $alias[0] -notmatch 'android.intent.action.MAIN' -or
            $alias[0] -notmatch 'android.intent.category.LAUNCHER' -or $alias[0] -notmatch 'android:icon' -or
            (($alias[0] -match 'android:enabled.*\)0x0\b') -ne ($icon -eq 'OceanLauncher'))) { throw "Invalid alias $icon" }
        Write-Output "PASS $icon -> MainActivity"
    }
    if (!($manifest -match "versionCode='$code' versionName='$([regex]::Escape($name))'")) { throw 'APK version does not match pubspec.yaml' }
    if ($manifest -match 'android\.permission\.INTERNET') { throw 'INTERNET is forbidden' }
    & "$tools\apksigner.bat" verify --verbose $apk
    Assert-BuildStep 'APK signature'
    $output = Join-Path $project 'dist'
    New-Item -ItemType Directory -Path $output -Force | Out-Null
    $version = [regex]::Match(($manifest -join ' '),"versionName='([^']+)'").Groups[1].Value
    if ($version -notmatch '^[0-9.]+$') { throw 'Unexpected app version' }
    $file = "expiry-$version-android.apk"
    $dest = Join-Path $output $file
    Copy-Item -LiteralPath $apk -Destination $dest
    $hash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
    "$hash  $file" | Set-Content -LiteralPath "$dest.sha256" -Encoding ascii
    Write-Output "PASS $dest $hash"
} finally { Pop-Location }
