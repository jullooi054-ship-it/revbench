$ErrorActionPreference = 'Stop'
$root = 'D:\123'
$zip  = Join-Path $root 'flutter_sdk.zip'
$dst  = Join-Path $root 'flutter'
$ver  = '3.50.3'
$url  = "https://storage.flutter-io.cn/flutter_infra_release/releases/stable/windows/flutter_windows_$ver-stable.zip"

function Log($m) { Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }

if (Test-Path (Join-Path $dst 'bin\flutter.bat')) {
  Log "SDK already installed at $dst"
} else {
  if (-not (Test-Path $zip) -or (Get-Item $zip).Length -lt 500MB) {
    Log "downloading $url"
    & curl.exe -L --retry 5 --retry-delay 2 -o $zip $url
    if ($LASTEXITCODE -ne 0) { throw "curl exit $LASTEXITCODE" }
  }
  Log ("zip size = {0} MB" -f [math]::Round((Get-Item $zip).Length/1MB,1))
  $unz = Join-Path $root 'flutter_unzip'
  if (Test-Path $unz) { Remove-Item $unz -Recurse -Force }
  New-Item -ItemType Directory -Force -Path $unz | Out-Null
  Log "extracting"
  & tar.exe -xf $zip -C $unz
  if ($LASTEXITCODE -ne 0) { throw "tar exit $LASTEXITCODE" }
  if (Test-Path (Join-Path $unz 'flutter\bin\flutter.bat')) {
    Move-Item (Join-Path $unz 'flutter') $dst
    Remove-Item $unz -Recurse -Force
  } else {
    throw "unexpected archive layout"
  }
  Log "extracted to $dst"
}

$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:GIT_TERMINAL_PROMPT = '0'

Log "flutter --version"
& (Join-Path $dst 'bin\flutter.bat') --version
if ($LASTEXITCODE -ne 0) { throw "flutter --version failed: $LASTEXITCODE" }

Log "dart --version"
& (Join-Path $dst 'bin\dart.bat') --version

Log "DONE"
