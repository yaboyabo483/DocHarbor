# 一键验证：pub get → analyze → test → 全量编译（flutter build bundle）。
# 不产出安装包，但能证明"整个 lib/ 可编译、单测与 SQLite 集成测试全绿"。
param(
  [string]$Flutter = "",
  [switch]$SkipPubGet
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if ($Flutter -eq "") {
  $local = Join-Path $root ".tools/flutter/bin/flutter.bat"
  $Flutter = if (Test-Path $local) { $local } else { "flutter" }
}

# 本机沙箱/全局环境不可写时，把 Flutter 的落盘位置全部收进项目内
$env:APPDATA = Join-Path $root ".tools/appdata"
$env:LOCALAPPDATA = Join-Path $root ".tools/localappdata"
$env:PUB_CACHE = Join-Path $root ".tools/pub-cache"
$env:TMP = Join-Path $root ".tools/tmp"
$env:TEMP = $env:TMP
$env:FLUTTER_SUPPRESS_ANALYTICS = "true"
$env:CI = "true"
foreach ($p in @($env:APPDATA, $env:LOCALAPPDATA, $env:PUB_CACHE, $env:TMP)) {
  New-Item -ItemType Directory -Force -Path $p | Out-Null
}

Write-Host "==> flutter pub get"
if (-not $SkipPubGet) { & $Flutter pub get; if ($LASTEXITCODE -ne 0) { throw "pub get 失败" } }

Write-Host "==> flutter analyze"
& $Flutter analyze --no-pub
if ($LASTEXITCODE -ne 0) { throw "静态分析未通过" }

Write-Host "==> flutter test"
& $Flutter test --no-pub
if ($LASTEXITCODE -ne 0) { throw "测试未通过" }

Write-Host "==> flutter build bundle（整个 lib/ 编译）"
& $Flutter build bundle --no-pub
if ($LASTEXITCODE -ne 0) { throw "编译失败" }

$kernel = Join-Path $root "build/flutter_assets/kernel_blob.bin"
if (Test-Path $kernel) {
  $mb = [math]::Round((Get-Item $kernel).Length / 1MB, 1)
  Write-Host ""
  Write-Host "全部通过：kernel_blob.bin ${mb}MB"
}
