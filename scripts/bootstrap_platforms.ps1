# 一次性生成 windows/ 与 android/ 平台脚手架，然后打补丁。
# 平台壳必须由 flutter create 生成（gradle wrapper 等含二进制，不适合手写进仓库）。
param(
  [string]$Flutter = "flutter",
  [string]$Org = "com.docharbor"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (-not (Get-Command $Flutter -ErrorAction SilentlyContinue)) {
  throw "找不到 flutter 命令。请先安装 Flutter SDK 并加入 PATH，或用 -Flutter 指定 flutter.bat 的完整路径。"
}

Write-Host "==> flutter create（仅补平台目录，不覆盖 lib/）"
& $Flutter create --platforms=windows,android --org $Org --project-name docharbor .

$gradle = Join-Path $root "android/app/build.gradle.kts"
$gradleGroovy = Join-Path $root "android/app/build.gradle"

if (Test-Path $gradle) {
  Write-Host "==> 补丁 android/app/build.gradle.kts（minSdk 24 / targetSdk 默认）"
  $text = Get-Content -LiteralPath $gradle -Raw -Encoding UTF8
  if ($text -notmatch "minSdk\s*=") {
    $text = $text -replace "(?m)^(\s*)defaultConfig\s*\{", "`$1defaultConfig {`r`n`$1    minSdk = 24"
  } else {
    $text = $text -replace "minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24"
  }
  Set-Content -LiteralPath $gradle -Value $text -Encoding UTF8 -NoNewline
} elseif (Test-Path $gradleGroovy) {
  Write-Host "==> 补丁 android/app/build.gradle（minSdk 24）"
  $text = Get-Content -LiteralPath $gradleGroovy -Raw -Encoding UTF8
  $text = $text -replace "minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 24"
  Set-Content -LiteralPath $gradleGroovy -Value $text -Encoding UTF8 -NoNewline
}

$manifest = Join-Path $root "android/app/src/main/AndroidManifest.xml"
if (Test-Path $manifest) {
  $m = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8
  if ($m -notmatch "android.permission.INTERNET") {
    $m = $m -replace "<application", "<uses-permission android:name=`"android.permission.INTERNET`" />`r`n    <application"
  }
  $m = $m -replace 'android:label="[^"]*"', 'android:label="DocHarbor"'
  Set-Content -LiteralPath $manifest -Value $m -Encoding UTF8 -NoNewline
}

Write-Host "==> 完成。下一步：scripts/build_windows.ps1 或 scripts/build_android.ps1"
