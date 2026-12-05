# Windows 便携版构建：产物 + data/ 同目录，不写注册表、不写 AppData。
# 注意：Flutter 需要符号链接把插件挂进 windows/flutter/ephemeral。
#   - 已开"开发者模式"并重新登录 → 可直接跑
#   - 否则请用提权进程跑本脚本（或以管理员身份启动 PowerShell）
param(
  [string]$Flutter = "",
  [switch]$SkipBootstrap
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if ($Flutter -eq "") {
  $local = Join-Path $root ".tools/flutter/bin/flutter.bat"
  $Flutter = if (Test-Path $local) { $local } else { "flutter" }
}

if (-not $SkipBootstrap -and -not (Test-Path (Join-Path $root "windows"))) {
  Write-Host "==> 缺少 windows/，先执行 bootstrap_platforms.ps1"
  & (Join-Path $PSScriptRoot "bootstrap_platforms.ps1") -Flutter $Flutter
}

Write-Host "==> flutter pub get"
& $Flutter pub get
if ($LASTEXITCODE -ne 0) { throw "pub get 失败（需要一次联网拉取依赖，之后可离线构建）" }

Write-Host "==> flutter analyze"
& $Flutter analyze --no-pub
if ($LASTEXITCODE -ne 0) { throw "静态分析未通过" }

Write-Host "==> flutter test"
& $Flutter test --no-pub
if ($LASTEXITCODE -ne 0) { throw "测试未通过" }

Write-Host "==> flutter build windows --release（便携模式）"
& $Flutter build windows --release --dart-define=DOC_HARBOR_PORTABLE=true
if ($LASTEXITCODE -ne 0) {
  throw "Windows 构建失败：确认 (1) 已装 VS Build Tools 的 C++ 工作负载与 Windows 11 SDK；(2) 当前进程能创建符号链接（开发者模式+重新登录，或直接用管理员 PowerShell 运行本脚本）"
}

$rel = Join-Path $root "build/windows/x64/runner/Release"
$dist = Join-Path $root "dist/docharbor-windows"
if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item (Join-Path $rel "*") $dist -Recurse -Force

# Flutter 自己的资源在 data/（flutter_assets、icudtl.dat 等），
# 应用数据固定落在 data/docharbor/，两者互不覆盖。
New-Item -ItemType Directory -Force -Path (Join-Path $dist "data/docharbor") | Out-Null

Write-Host ""
Write-Host "构建完成：$dist"
Get-ChildItem $dist | Format-Table Name, Length -AutoSize
Write-Host "便携性验证：运行后配置/数据库/附件应只出现在 $dist\data\docharbor\ 内。"
