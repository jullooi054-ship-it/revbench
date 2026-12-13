# 在本机跑 flutter/dart：把家目录、pub 缓存都指进工作区，避开沙箱对 %APPDATA% 的拦截。
# 用法：powershell -ExecutionPolicy Bypass -File _tools\fl.ps1 pub get
$env:HOME = 'D:\123\.home'
$env:APPDATA = 'D:\123\.appdata'
$env:LOCALAPPDATA = 'D:\123\.localappdata'
$env:PUB_CACHE = 'D:\123\pub-cache'
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:TEMP = 'D:\123\.temp'
$env:TMP = 'D:\123\.temp'
foreach ($d in @($env:HOME, $env:APPDATA, $env:LOCALAPPDATA, $env:PUB_CACHE, $env:TEMP)) {
  if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
}
& 'D:\123\flutter\bin\flutter.bat' @args
exit $LASTEXITCODE
