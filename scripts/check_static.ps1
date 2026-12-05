# 无 Flutter SDK 时也能跑的静态自检：相对 import 是否都能解析、代码里有没有残留占位。
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$dartFiles = Get-ChildItem -Recurse -File -Filter *.dart -Path (Join-Path $root "lib"), (Join-Path $root "test")
$missing = @()
foreach ($f in $dartFiles) {
  $text = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8
  foreach ($m in [regex]::Matches($text, "import\s+'([^']+)'")) {
    $p = $m.Groups[1].Value
    if ($p -like "dart:*" -or $p -like "package:*") { continue }
    $target = [System.IO.Path]::GetFullPath((Join-Path $f.DirectoryName $p))
    if (-not (Test-Path -LiteralPath $target)) {
      $missing += "$($f.Name) -> $p"
    }
  }
}

$todos = @()
foreach ($f in $dartFiles) {
  $lines = Get-Content -LiteralPath $f.FullName -Encoding UTF8
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match "\b(TODO|FIXME|XXX)\b") { $todos += "$($f.Name):$($i + 1)" }
  }
}

$totalLines = ($dartFiles | ForEach-Object { (Get-Content -LiteralPath $_.FullName -Encoding UTF8).Count } | Measure-Object -Sum).Sum

Write-Host "dart 文件：$($dartFiles.Count) 个，$totalLines 行"
if ($missing.Count -eq 0) {
  Write-Host "相对 import：全部可解析 ✔"
} else {
  Write-Host "相对 import 缺失 $($missing.Count) 处：" -ForegroundColor Red
  $missing | ForEach-Object { Write-Host "  $_" }
}
if ($todos.Count -eq 0) {
  Write-Host "TODO/FIXME：无 ✔"
} else {
  Write-Host "TODO/FIXME：$($todos.Count) 处" -ForegroundColor Yellow
  $todos | ForEach-Object { Write-Host "  $_" }
}

if ($missing.Count -gt 0) { exit 1 }
