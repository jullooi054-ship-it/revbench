# revbench · 移交说明（Handover）

> 状态：**已通过 DevFlow 四道闸门**（规格卡 / UI 定稿 / 校验证据 / 审查清零）。
> 环境：Flutter 3.50.3 stable · Dart 3.14.3 · `D:\123\flutter`。
> 结果：`flutter analyze` 0 error 0 warning（3 条 Flutter 3.50 的 material 迁移 info）、`flutter test` **47/47 全绿**。
> 审查：六轮（4→6 轮，A/B 两位 → 后两轮只留 glm 一位），最终裁决 **0 致命 / 0 严重**，可交付。
> 还没做的只有「真 arm64 APK / 砸壳 IPA 上机」，本机没有样本。

## 一、怎么跑

```powershell
cd D:\123\revbench
powershell -NoProfile -ExecutionPolicy Bypass -File _tools\fl.ps1 pub get
powershell -NoProfile -ExecutionPolicy Bypass -File _tools\fl.ps1 analyze
powershell -NoProfile -ExecutionPolicy Bypass -File _tools\fl.ps1 test test/aarch64_test.dart test/parsers_test.dart test/regression_test.dart
powershell -NoProfile -ExecutionPolicy Bypass -File _tools\fl.ps1 run      # 接安卓真机/模拟器
```

`_tools\fl.ps1` 做三件事：把 `HOME / APPDATA / LOCALAPPDATA / PUB_CACHE / TEMP` 指到 `D:\123` 下、设 `PUB_HOSTED_URL` 与 `FLUTTER_STORAGE_BASE_URL` 走国内镜像、再调 `D:\123\flutter\bin\flutter.bat`。
**必须在完整权限下跑**：flutter 工具要启动子进程走管道，受限模式下报 `CreateFile failed 5`。

## 二、六轮审查流水

| 轮 | 裁决 | 致命/严重/一般 | 关键发现 |
|---|---|---|---|
| 4（A/B 双跑） | ❌ | A: 0/2/12 · B: 0/3/9 | 截断 deflate 静默、预算误伤合法大包、cmp/cmn 渲染错、EOCD 注释魔数、IPA 候选上限、AXML UTF-8 池 |
| 5（A） | ❌ | 0/1/3 | 上轮 2 严重清零；本轮新引入 1 严重（dex 被单独套 32MB 上限） |
| 5（B） | ✅ | 0/0/3 | 三个严重全清零 |
| 6（B） | ✅ | 0/0/2 | 三条一般核销，新增两条同轮修完 |

## 三、改了什么（汇总）

交接单第 3 节的 **1 致命 + 6 严重 + 8 一般**全部落地：

- **P0 zip 炸弹**：新写 `lib/services/zip_reader.dart`（自实现 EOCD / ZIP64 EOCD / locator、逐条读 local header、`ZLibDecoder` 分块流式解压），移除 `package:archive` 依赖。
- **S1 IPA 零分析**：改读文件头魔数，zip 内按 `Payload/*.app/<同名>`、`*.framework/<同名>` 优先级打分 + 结构双判。
- **S2 iOS 符号过滤写反**：只留 `N_SECT`，先剔 `N_STAB`，并按 `__text` 的 section 序号过滤。
- **S3 Android 函数跳不了**：`elf_parser.dart` 新增 `.dynsym`/`.symtab` 解析（64/32 位双布局、`sh_link` 取串表、STT_FUNC + `.text` 区间）。
- **S4 ldrb/strh**：按 size 选助记符，补 opc=2 符号扩展到 x、opc=3 的 `ldrsb/ldrsh(w)` 与 `prfm`。
- **S5 FAT base**：`__text`/`__cstring`/`LC_SYMTAB` 三处统一 `base + sliceRelativeOffset`。
- **8 条一般项**：超限改抛；分块读文件；`_jumpTo` 先清搜索；行高 30→32；AXML 用 headerSize；逻辑移位补 N 位；`_looksMacho` 加校验；LDP/STP 基址支持 sp。

审查官额外抓出并修掉的：

- 截断 deflate 静默 → 长度下界 + **CRC32** 双层校验。
- 预算误伤 → **单条目 128MB + 总预算 400MB** 两层；`_CapSink.add` 与 `_readStored` 都先 `budget.consume` 再查单条目。
- EOCD 注释伪签名 → 定位时校验 `i + 22 + commentLen == 尾长`。
- AXML UTF-8 池用字节数而非字符数。
- `cmp`/`cmn` 折叠、`blr`、`SMULH/UMULH`、LDR/STR 的 sp/zr 语义。
- dex 与 native 符号合并（原来有 ELF 符号就整段丢 dex 方法）。
- UI 选中行接线（`AppColors.selBg` 曾是死代码）、行内 `maxLines:1` 防裁字、换样本清高亮。
- 跳过条目原因透出（`Analysis.notes`），用户不再对着空结果猜。

全部固化成 `test/regression_test.dart` 的 15 条回归用例。

## 四、已知遗留（都不够严重级）

- SMADDL/SMSUBL 族输出 `.word`（未实现但明确标出，不误报成 `mul`）。
- PRFM 缺 hint 操作数。
- zip 条目名非 UTF-8 时按 latin1 兜底，老 APK 的 GBK 资源名会乱码。
- `rawPrimary` 常驻内存（Hex 页与侧栏快照基于它）。
- 三份 64 位读取实现未合并（行为一致，合并要牵动 4 个文件）。
- 两条 200MB 条目卡在 400MB 预算线时仍静默（模型固有边界，危害封顶为有界解压，不 OOM）。

## 五、结构

```
revbench/
├─ pubspec.yaml             # file_picker / flutter_lints / flutter_test / flutter_launcher_icons
├─ analysis_options.yaml
├─ SPEC.md                  # 需求规格卡
├─ PLAN.md                  # 实施计划 P1~P8
├─ UI-定稿.md                # S3 UI 定稿（分区线框 + 材质稿两张 SVG）
├─ S4-校验报告.md            # 49 项，每项带命令/断言证据
├─ S5-审查报告-{A,B,A5,B5,B6}.md  # 六轮审查记录
├─ 交接.md                   # 原始交接单（问题清单基准）
├─ assets/icon/app_icon.png  # 应用图标源图（1024×1024，机械蟑螂）
├─ android/ ios/             # 平台骨架（flutter create 补出，应用名已改「逆向工作台」）
├─ _tools/
│  ├─ fl.ps1                # 本机跑 flutter 的包装脚本
│  └─ make_icon.py          # 图标转 PNG 脚本
├─ test/
│  ├─ fixtures.dart         # 手写字节夹具：ZIP / ZIP64 / 炸弹 / ELF64 / FAT Mach-O / AXML
│  ├─ aarch64_test.dart     # 反汇编与 CFG 断言（18 条）
│  ├─ parsers_test.dart     # 解包/炸弹/ELF/Mach-O/端到端 APK+IPA（14 条）
│  ├─ regression_test.dart  # 审查官抓出的缺陷回归（15 条）
│  └─ app_smoke_test.dart   # UI 冒烟（2 条）
└─ lib/
   ├─ main.dart / theme.dart / models.dart
   ├─ screens/workbench_screen.dart
   └─ services/{analyzer,zip_reader,elf_parser,macho_parser,dex_parser,aarch64}.dart
```

## 六、应用图标

源图在 `assets/icon/app_icon.png`（1024×1024，机械蟑螂：黑紫红配色 + 芯片纹路 + USB 尾巴）。
换图标流程：替换这张图 → `fl.ps1 pub get` → `fl.ps1 pub run flutter_launcher_icons`。
生成结果：Android `mipmap-{m,h,x,xx,xxx}hdpi/ic_launcher.png` 5 个，iOS `AppIcon.appiconset` 21 个尺寸。
应用显示名已改成「逆向工作台」（`AndroidManifest.xml` 的 `android:label` 与 iOS `CFBundleDisplayName`）。

## 七、出 iOS 安装包（ipa）

**Windows 上做不出来，这是工具链限制。** 实测证据：

```
flutter build ipa  → Could not find a subcommand named "ipa" for "flutter build".
flutter build -h   → 可用子命令只有 aar / apk / appbundle / bundle / web / windows
```

Flutter 的 iOS 构建目标只在 macOS 上暴露（依赖 Xcode 的 clang 与 iphoneos SDK）。本机也没有 Android SDK，所以连 apk 都打不了。

### 路径 A：有 Mac（推荐，最快）

```bash
chmod +x _tools/build_ipa_macos.sh
./_tools/build_ipa_macos.sh
```

脚本做的事：`flutter pub get` → `flutter build ios --release --no-codesign` → 把 `Runner.app` 塞进 `Payload/` 打成 zip → 产出 `build/revbench-unsigned.ipa`。

产物是**未签名 ipa**，拖进 AltStore / Sideloadly / iloader，用你的 Apple ID 重签后装到手机。未签名 ipa 不能直接双击安装，必须过一遍重签，这是 iOS 的签名机制。

### 路径 B：没有 Mac（用 GitHub Actions）

仓库里已放好 `.github/workflows/ios-unsigned-ipa.yml`：

```bash
git init && git add -A && git commit -m "revbench"
git remote add origin <你的仓库地址>
git push -u origin main
```

然后在 GitHub 页面 Actions → **iOS unsigned ipa** → Run workflow，约 10 分钟出 `revbench-unsigned-ipa` artifact，下载即得 ipa。打 `v*` 标签也会自动触发。

workflow 里带了 `flutter analyze` 与 `flutter test` 两步，测试不过不会出包。

### 手机上怎么把样本喂进去

`Info.plist` 已开 `UIFileSharingEnabled` 与 `LSSupportsOpeningDocumentsInPlace`：
用「文件」App 把 APK / 砸壳 IPA 拷到「我的 iPhone → 逆向工作台」目录，再在 App 里点「导入」即可。
iOS 上 `file_picker` 走系统文档选择器，不需要额外权限。

## 八、需要你补的一档

拿真样本上机，把 `flutter run` 的实际表现贴回来：

1. 真 arm64 APK：包名 / 模块数 / 架构 / 反汇编条数 / 点函数能否跳到对应汇编行。
2. 真砸壳 IPA：函数页真地址符号 / 反汇编条数。
3. 大包（>300MB 原始或解压总量 >400MB）是否给出「已跳过超大条目」而不是闪退。
