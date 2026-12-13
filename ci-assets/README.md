# ci-assets

二进制文件（应用图标 PNG、gradle-wrapper.jar）的 base64 文本副本。

推送本仓库用的 GitHub 连接器只接受 UTF-8 文本文件，所以二进制文件以
`*.b64` 形式存放在这里，CI 构建前由 `restore.py` 还原到原路径。
本地开发时不需要管这个目录，直接用原文件即可。
