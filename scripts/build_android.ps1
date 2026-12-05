# Android APK 构建。
# 需要 JDK 17+（Gradle 8 / AGP 8 不再支持 JDK 8）与 Android SDK。
param(
  [string]$Flutter = "flutter",
  [string]$JavaHome = "",
  [switch]$SkipBootstrap
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if ($Flutter -eq "flutter" -and -not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  $local = Join-Path $root ".tools/flutter/bin/flutter.bat"
  if (Test-Path $local) { $Flutter = $local }
}

if ($JavaHome -ne "") { $env:JAVA_HOME = $JavaHome }

if (-not $SkipBootstrap -and -not (Test-Path (Join-Path $root "android"))) {
  Write-Host "==> 缺少 android/，先执行 bootstrap_platforms.ps1"
  & (Join-Path $PSScriptRoot "bootstrap_platforms.ps1") -Flutter $Flutter
}

Write-Host "==> flutter pub get"
& $Flutter pub get
if ($LASTEXITCODE -ne 0) { throw "pub get 失败" }

Write-Host "==> flutter build apk --release"
& $Flutter build apk --release
if ($LASTEXITCODE -ne 0) { throw "APK 构建失败" }

Write-Host ""
Write-Host "APK: build/app/outputs/flutter-apk/app-release.apk"
