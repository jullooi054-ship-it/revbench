# revbench · 手机逆向工作台

导入 Android APK 或砸壳 iOS Mach-O，在手机上做**离线静态分析**：AArch64 反汇编、函数/字符串列表与搜索、Hex 查看、控制流图。

纯本地运行，不联网，不上传任何样本。

![应用图标](assets/icon/app_icon.png)

## 功能（一期）

- **AArch64 反汇编**：地址 / 机器码 / 汇编三列，`itemExtent` 对齐，长指令省略不裁字
- **函数页**：Android 侧 ELF `.dynsym`/`.symtab` 的真实函数符号（带地址可跳转）+ dex 方法（无地址可搜索）；iOS 侧 Mach-O `LC_SYMTAB` 的 `N_SECT` 函数
- **字符串页**：dex 字符串池 / Mach-O `__cstring`
- **Hex 查看**：16 字节一行，20 行一页
- **CFG**：基本块与后继列表
- **搜索与跳转**：搜索过滤函数 / 字符串 / 地址；点带地址的函数跳到对应汇编行

明确不做（二期）：ARM32 / x86 反汇编、Frida 动态调试、自动脱壳、无 root 直接读已安装 App。

## 环境

Flutter 3.50.3 stable · Dart 3.14.3

## 构建与测试

```bash
flutter pub get
flutter analyze
flutter test                  # 49 条：反汇编 18 + 解析器 14 + 回归 15 + UI 冒烟 2
flutter run                   # 接安卓真机 / 模拟器
```

## 下载

预构建的 iOS 未签名 IPA 在 [Releases](https://github.com/jullooi054-ship-it/revbench/releases) 页面。IPA 未签名，需要用你自己的 Apple ID 通过 AltStore / Sideloadly 等工具重签后安装到自己的 iPhone。

## 使用说明

revbench 是离线静态分析工具：导入你有权分析的 APK / IPA 样本，在本机查看反汇编、函数、字符串与控制流图。所有分析都在设备本地完成，不联网、不上传样本。请仅将本工具用于你自有软件的分析、学习与研究。

## iOS 安装包（ipa）

Windows 版 Flutter 没有 `build ipa` 子命令，iOS 构建只在 macOS 上可用。两条出包路径：

**有 Mac**：

```bash
flutter build ios --release --no-codesign
# 将 build/ios/iphoneos/Runner.app 放进 Payload/ 后打包为 ipa
mkdir -p build/ios/ipa/Payload
cp -R build/ios/iphoneos/Runner.app build/ios/ipa/Payload/
cd build/ios/ipa && zip -qr revbench-unsigned.ipa Payload
```

**没有 Mac**：用仓库自带的 GitHub Actions。

1. 推到 GitHub
2. Actions → **iOS unsigned ipa** → Run workflow
3. 约 10 分钟后在 Releases 或 Artifacts 下载 `revbench-unsigned.ipa`

产物是**未签名 ipa**，用 AltStore / Sideloadly / iloader 拿 Apple ID 重签后装到手机。

## 关键实现

- **zip 读取**：`lib/services/zip_reader.dart` 自己实现（不依赖 `package:archive`），支持 ZIP64、逐条读 local header、`ZLibDecoder` 分块流式解压
- **防 zip 炸弹**：单条目 128MB + 总预算 400MB 两层；真实解压字节边解边累计，超限即中止
- **完整性校验**：中央目录声明长度做下界 + CRC32 交叉校验，截断或内容损坏都能抓出来
- **架构判定**：读文件头魔数而不是扩展名，IPA 里无扩展名的主二进制与框架二进制都能识别
- **FAT 支持**：每个 slice 的文件偏移统一 `base + sliceRelativeOffset`

## 工程结构

```
lib/
├─ main.dart / theme.dart / models.dart
├─ screens/workbench_screen.dart
└─ services/
   ├─ analyzer.dart      # 总调度：分派 / 防炸弹 / AXML 包名 / 后台 isolate
   ├─ zip_reader.dart    # 自实现 zip：ZIP64 / 流式解压 / 预算 / CRC
   ├─ elf_parser.dart    # ELF section + .dynsym/.symtab 函数符号
   ├─ macho_parser.dart  # Mach-O / FAT：__text / __cstring / LC_SYMTAB
   ├─ dex_parser.dart    # DEX 字符串 / 类方法
   └─ aarch64.dart       # AArch64 反汇编 + CFG
test/                    # 夹具与断言（含回归测试）
```

## 文档

- [SPEC.md](SPEC.md) — 需求规格卡
- [PLAN.md](PLAN.md) — 实施计划
- [UI-定稿.md](UI-定稿.md) — UI 定稿（分区线框 + 材质稿）

## 已知遗留

SMADDL/SMSUBL 族输出 `.word`（未实现但明确标出，不误报成 `mul`）；PRFM 缺 hint 操作数；非 UTF-8 条目名按 latin1 兜底；`rawPrimary` 常驻内存。

## 许可证

本项目采用 [MIT License](LICENSE) 开源。
