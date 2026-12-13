# ci-assets

二进制文件的 base64 文本副本。推送本仓库用的 GitHub 连接器只接受
UTF-8 文本且单批有大小限制，所以二进制文件以 `*.b64`（大文件拆成
`*.b64.partNNN`）形式存放在这里，CI 构建前由 `restore.py` 还原。

这里只放 CI 无法自己生成的文件：应用图标源图 `app_icon.png`
（256 色压缩版，本地原图未动）、启动图占位图、gradle-wrapper.jar。
iOS/Android 各尺寸图标由 CI 里的 flutter_launcher_icons 从源图生成。
本地开发时不需要管这个目录。
