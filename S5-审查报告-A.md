## 🔎 审查报告 · 第 4 轮（审查官 A）

> 审查对象：`D:\123\revbench`（Flutter 3.50.3 / Dart 3.14.3，本机真跑）
> 验收基准：`交接.md` 第 3 节的 P0 / S1–S5 + 8 条一般项
> 本轮实际执行：`flutter analyze`、`flutter test`（32/32 绿）、20 万随机字 fuzz、5 千组垃圾输入 fuzz、6 个针对性探针（临时探针文件跑完已删除）

### 裁决：❌ 不通过

### 问题清单

| # | 级别 | 维度 | 问题 | 位置 | 复现/证据 | 修复建议 |
|---|---|---|---|---|---|---|
| 1 | 严重 | 正确性 | 截断/损坏的 deflate 流被静默接受：解压出半截数据、零报错，后续按"完整文件"继续分析 | `lib/services/zip_reader.dart:205-220`（`_inflate`：`dec.close()` 后直接 `takeBytes()`，没有任何"inflate 是否正常收尾"的校验） | 探针：原始 200000 字节 → deflate → 尾部截掉 100 字节并同步调小中央目录 compSize → `extract()` **无异常**，返回 175181 字节（`异常=Null, 返回长度=175181`）。即 12.5% 数据凭空消失且调用方无从察觉 | 解压结果用中央目录里的 CRC32 交叉校验（`ZipEntry` 加 `crc32` 字段；CRC 是独立字段，不属于"大小不可信"那一类）；不匹配抛 `ZipFormatException` 并跳过该条目 |
| 2 | 严重 | 正确性 / 需求 | 200MB 全局解压预算把**合法**大包判成"zip 炸弹"并整体中止；`.so` 提取既无条数上限也无单文件上限 | `lib/services/analyzer.dart:118`（`budget = UnzipBudget(kMaxUncompressed)`）、`lib/services/analyzer.dart:140-155`（`.so` 循环逐个整份解压）、`lib/services/analyzer.dart:237-248`（`_tryExtract` 对 `ZipBombException` 直接 rethrow） | 探针：一个含 3 个 68MB `.so` 的**正常** APK → `analyzeBytes` 抛 `ZipBombException('实际解压已超过 200MB 上限，疑似 zip 炸弹，已中止')`，整个分析终止，零部分结果。真实 APK/IPA 的 `.so`+框架总量过 200MB 即触发 | 拆成「单条目上限（如 64MB）+ 总预算」两层；超限时降级为跳过该条目 + 日志提示，而不是整体中止；Android 侧只取 `lib/arm64-v8a/` 下的条目，避免为找 arm64 先把 32 位 `.so` 全解一遍 |
| 3 | 一般 | 正确性 | zip 注释里含 EOCD 魔数（`50 4B 05 06`）时，**完全合法**的 zip 直接打不开 | `lib/services/zip_reader.dart:232-238`（从尾部往前找第一个 `0x06054b50` 就用，没有校验 commentLen 与尾长自洽） | 探针：EOCD `commentLen=8`、注释内容塞 `50 4B 05 06` 的合法 zip → `ZipFormatException('中央目录大小 0 不合理')`；定位到的"假 EOCD"在注释里，真实中央目录根本没被读到 | 定位 EOCD 时同时要求 `tail.length - (i + 22) == commentLen`（读 EOCD 的 commentLen 字段自校验），不满足就继续往前找 |
| 4 | 一般 | 需求一致性 | IPA 候选上限 8 会把排在第 9 位之后的真主二进制整包丢掉，结果是 `arch=未知`、反汇编 0 条 | `lib/services/analyzer.dart:183-186`（`if (text != null \|\| tried >= 8) break;`） | 探针：10 个候选（9 个短名假件 + 第 10 个才是真 arm64 Mach-O）→ `arch=未知, disasm=0, functions=0`，整包零分析 | 主二进制按路径优先级排序（`Payload/*.app/<同名>` 优先）并优先试；上限只作用在"框架类"候选上，或提到 16 并在日志里说明"已跳过 N 个候选" |
| 5 | 一般 | 正确性 | AXML **UTF-8** 字符串池按 UTF-16 字符数当字节数读，非 ASCII 字符串被截断 | `lib/services/analyzer.dart:325-357`（`_poolStr` 的 utf8 分支：`len` 取的是 UTF-16 字符数，却当成要读的字节数） | 探针：按 AOSP 规范造 UTF-8 池（长度字段 1 字节）→ ASCII 包名正确解析出 `com.test.app`；含中文的包名解析成 `com.测试`（期望 `com.测试.app`，原串 10 字符 / 14 utf8 字节），尾部被切掉 | utf8 分支改成读「UTF-8 字节数」那个字段作为字节长度，字符数字段只做交叉校验 |
| 6 | 一般 | UI 一致性 | UI 定稿里的"选中行"（`rgba(45,212,191,.16)` 底色 + 左侧 2px 青绿竖条）**根本没接上**：`_rowBox` 的 `hi` 参数无任何调用点传 true，`AppColors.selBg` 是死代码 | `lib/screens/workbench_screen.dart:236-243`、`lib/theme.dart:13`、`UI-定稿.md:171` | grep 全仓 `hi:` 只命中定义处 1 处；5 处 `_rowBox(...)` 调用全部未传 `hi`；`selBg` 除定义外 0 引用 | 加选中行状态（反汇编行/函数行点击置选中），`_rowBox(hi: idx == _selected)` |
| 7 | 一般 | 需求一致性 | APK 同时含原生符号与 dex 时，**dex 的 Java 方法被整段丢弃**，函数页只剩 native 符号 | `lib/services/analyzer.dart:158-175`（`if (functions.isEmpty)` 才用 dex 方法填 functions；有 ELF 符号时该分支不进） | 代码路径复算：`analyzeBytes(AXML + arm64 .so + classes.dex)` → `functions` 只含 `elf.funcs`，dex 方法一条不进列表。SPEC 核心功能 2「函数/字符串列表」在 Android 侧只剩 native 一半 | dex 方法与 native 符号合并进同一列表（addr=-1 的沿用现有「无地址」图标区分） |
| 8 | 一般 | 代码质量 | `analyzeBytes` 内存路径从不 `close()` ZipReader，与 `analyzeEntry` 的 try/finally 不对称 | `lib/services/analyzer.dart:50` | 代码阅读：`_MemSource.close()` 今天是空实现 → 当前不漏 fd；一旦源换成文件就是真泄漏 | 内存路径也用 try/finally 调 `zr.close()`，两条路径对称 |
| 9 | 一般 | 代码质量 | 64 位读取有三份各写各的实现；`_cstrBounded` 在两个文件里逐字重复 | `lib/services/zip_reader.dart:337`（`<<32`）、`lib/services/elf_parser.dart:217-219`（`+`）、`lib/services/macho_parser.dart:71-73`（逐字节 `<<`）；`macho_parser.dart:258-266` 与 `elf_parser.dart:221-229` 函数体完全一致 | 实测：`_u8` 与乘法版对 0x8000000000000000 都回绕成 `-9223372036854775808`（数值本身无偏差），但三份实现语义各不相同、`_u8be` 对 `b[o]>=0x80` 时 `<<56` 直接进符号位 | 抽一个公共的 `uint64` 读取（`ByteData.getUint64`）替掉三份，三处统一 |
| 10 | 一般 | 正确性 | Mach-O 的 dylib 列表漏掉 `LC_LOAD_WEAK_DYLIB`/`LC_LAZY_LOAD_DYLIB`/`LC_LOAD_UPWARD_DYLIB`/`LC_ID_DYLIB`，且**注释与常量对不上**（`0x8000001F` 是 `LC_REEXPORT_DYLIB`，不是 `LC_LOAD_WEAK_DYLIB`） | `lib/services/macho_parser.dart:162`（`cmd == 0xC \|\| cmd == 0x8000001F`） | 代码比对：注释写"LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB"，实际常量是 `0xC` 与 `0x8000001F` | 改成 `0xC`/`0xD`/`0x18\|LC_REQ_DYLD`/`0x20`/`0x23`/`0x8000001F` 全集，注释按实际常量写 |
| 11 | 一般 | 代码质量 | Mach-O 的"函数"列表把**所有** `N_SECT` 符号都收进来（数据符号、字符串符号、局部符号混在一起），无类型过滤、无去重 | `lib/services/macho_parser.dart:227-241` | 代码阅读：过滤条件只有 N_STAB、N_SECT、`n_value>0` 三条，`n_desc` 里的 LOCAL/GLOBAL/WEAK 一律不区分 | 按 `n_type & N_TYPE`（`0x0E`）配合 `n_desc & N_WEAK_DEF`/外部可见性再过滤一轮，或用 `LC_FUNCTION_STARTS` 辅助圈定函数区间 |
| 12 | 一般 | 需求一致性 | CFG 页只是"块 + 后继地址"的文字列表，没有图；SPEC 核心功能 4 的措辞是"控制流图" | `lib/screens/workbench_screen.dart:347-363`、`SPEC.md:8` | 代码阅读：`_cfgView` 每行两个 `Text`（块起始 + `→ 后继: 0x…`），无连线、无布局计算；SPEC 的"输出"行写的是"CFG 基本块"，所以按 SPEC 输出口径勉强达标，按核心功能措辞不达标 | 用 `CustomPainter` 画块与边；或把 SPEC 核心功能 4 的措辞改成"基本块与后继列表"以对齐实现 |
| 13 | 一般 | 校验报告真实性 | S4 报告"每一条都有对应断言把它钉住"不成立：本轮查出的缺陷（截断 deflate、EOCD 注释魔数、200MB 预算误伤）仓库里一条断言都没有；"另跑 300000 条随机字 fuzz"也没有仓库内可复现产物 | `S4-校验报告.md:46`、`S4-校验报告.md:72`、`test/parsers_test.dart`、`test/aarch64_test.dart` | 我重跑 200000 条随机 32 位字过 `disasmAArch64`+`buildCfg` → `throws=0`（结论一致，但证据不在仓库里，无法由第三方复现）；仓库自带 32 条断言覆盖不到上述 3 条 | 3 条缺陷各先写成一条会失败的用例钉住，再改实现；fuzz 落成 `test/` 里固定种子的用例 |
| 14 | 一般 | 代码质量 | 死代码与无效状态：`ZipReader.find()` 无人调用；`uncompSize` 解析后从不使用；`theme.dart` 的 `textTheme`/`snackBarTheme` 与界面无关（样式全硬编码），`bodyMedium` 14px 与 UI 定稿"正文 12~13"不符 | `lib/services/zip_reader.dart:156-161`、`lib/services/zip_reader.dart:281`、`lib/services/zip_reader.dart:301`、`lib/theme.dart:22-28` | grep `find(` 在 `lib/` 下 0 调用；`uncompSize` 仅在 281/291-311 被赋值后未使用；`workbench_screen.dart` 里所有 `TextStyle` 手写，不走 `theme.textTheme` | 删 `find()`；`uncompSize` 只在需要时保留；`theme.dart` 删掉无效覆盖，或把 `bodyMedium` 改成 13 |
| 15 | 🔵 建议 | UI | 反汇编列表用 `itemExtent: 32` 固定行高，第三列长指令文本默认换行会超出固定行高被裁 | `lib/screens/workbench_screen.dart:255`、`lib/screens/workbench_screen.dart:265` | 代码阅读：第三列 `Expanded` 内 `Text` 默认 `softWrap=true`，375px 宽下 `stp x29, x30, [sp, #-16]!` 一类指令会折行，超出 `itemExtent` 被裁/触发 overflow | 第三列 `Text` 加 `maxLines:1` + `TextOverflow.ellipsis`，或行高改自适应 |
| 16 | 🔵 建议 | 正确性 | `prfm` 只输出 `prfm [x1]`，缺 ARM 标准的提示符（`pldl1keep` 等） | `lib/services/aarch64.dart:98`、`lib/services/aarch64.dart:109` | 代码阅读：ARM ARM 中 PRFM 带 hint 操作数 | 输出 `prfm pldl1keep, [x1]` 一类完整形式 |
| 17 | 🔵 建议 | 兼容性 | 无 UTF-8 标志位的条目名按 utf8→latin1 兜底，老 APK 的 GBK 资源名会变乱码 | `lib/services/zip_reader.dart:323-330` | 代码阅读：`_decodeName` 先 `utf8.decode`，失败才 `latin1.decode` | 加一层 GBK 兜底判断（乱码率高的条目按 GBK 再解一次） |
| 18 | 🔵 建议 | 性能 | 分析结果把整个 `.so`/`dex` 常驻内存（`rawPrimary`），Hex 页与侧栏快照都基于它 | `lib/models.dart:48`、`lib/screens/workbench_screen.dart:311`、`lib/screens/workbench_screen.dart:411` | 代码阅读：`rawPrimary` = 解压出来的完整 `.so` 字节，手机上 50MB+ 常驻 | Hex 页改为按需从源 zip 随机读，或只保留前 N MB |

### 结论
本轮共 0 个致命、2 个严重、12 个一般。

（另有 4 条 🔵 建议级已知遗留，即上表 #15–#18，不计入上述计数。）

**本轮核对通过 / 不算问题的项（留档，避免下轮重复翻案）**

- **交接单 P0（zip 炸弹）**：`zip_reader.dart:190-192` 的 `off+size > 源长度` 边界检查确实在分配**之前**，`_readStored` 已改用 `BytesBuilder` 分块，不再按中央目录声明值预分配。探针 `fakeCompSize=0x7FFFFFFF` → `ZipFormatException('条目数据区越界：off=35 size=2147483647 len=111')`，RSS 增长 0.02MB。S4 报告该条为真。
- **S1 IPA 无扩展名主二进制**：`analyzer.dart:226-235` 路径判定 + `isMachOMagic` 结构判定双保险，夹具 `Payload/Test.app/Test` 出 `arch=arm64 / disasm 4 / _main` ✅。
- **S2 N_SECT/N_UNDF**：`macho_parser.dart:233-234` 先剔 N_STAB 再只留 `(nType & 0x0E) == 0x0E` ✅（与 ARM nlist 掩码一致）。
- **S3 ELF 符号表**：`elf_parser.dart:174-211` 解析 `.symtab`/`.dynsym`，`sh_link` 取串表（`rows[link][4]/[5]`），只留 `STT_FUNC` + `st_shndx!=0` + 落在 `.text` 区间 ✅。
- **S4 LDR/STR 助记符**：`aarch64.dart:88-111`。按 ARM ARM《Load/store register (unsigned immediate)》表逐格核对：`size=(w>>30)&3`、`opc=(w>>22)&3` 位位正确，16 个 (size,opc) 组合的助记符与 ARM ARM 完全一致（含 `ldrsb/ldrsh/ldrsw` 的 x/w 目标寄存器、`size=10 opc=11` 与 `size=11 opc=10` 的 PRFM、`size=11 opc=11` 回落 `.word`）。**自建 16 组合全表核对通过，不采信测试通过即正确**。
- **S5 FAT base 偏移**：`macho_parser.dart:158`（`__text`）、`189-190`（`__cstring`）、`222-226`（`LC_SYMTAB`）三处均走 `base + sliceRelativeOffset` ✅。
- **`_u8` 的 int64 移位**：实测 `_u8` 与乘法版对同一 64 位值结果一致（均回绕成负数），**不是数值错误**，只列 🔵（见 #9）。
- **资源泄漏**：`analyzeEntry` 路径 `RandomAccessFile` 全部 try/finally 关闭（`analyzer.dart:37-42`、`53-61`、`64-79`、`zip_reader.dart:136-146`、`77-82`）；内存路径见 #8。
- **安全面**：解压数据只进内存、全仓无任何文件写入（`lib/` 仅 `File(path).openSync()` 只读）→ 无 zip 路径遍历落盘风险；grep 无 `Process.run`/`HttpClient`/`Socket`/`eval`；无硬编码密钥；加密条目被 `supported` 拦住（`zip_reader.dart:31`）；日志只记文件名/计数/地址，无敏感数据。依赖仅 `file_picker 8.3.7` + `flutter_lints 4.0.0`（`pubspec.lock:75`、`:88`），`package:archive` 已移除。
- **畸形输入鲁棒性**：ELF/Mach-O 全长度截断 + 5000 组随机垃圾（含伪造 4 种魔数）→ **真异常 0**；20 万随机指令字 fuzz → **throws=0**。
- **S4 报告其余 20 余条逐条复跑**：依赖版本、analyze 0 error/0 warning/3 info、test 32/32 全绿、AXML headerSize、逻辑移位 N 位、LDP/STP、CFG 后继、端到端 APK/IPA、无外联 —— 与报告文字相符，未发现虚报。

交接单第 3 节的 1 致命 + 6 严重 + 8 一般项在代码里**确实都落到位了**（P0 炸弹、IPA 无扩展名识别、N_SECT 过滤、ELF 符号表、ldrb/strh 助记符、FAT base 三处偏移，外加 8 条一般项），S4 报告里那 20 余条证据我也逐条复跑过，没有虚报。本轮的两个严重项都出在 **P0 防护自身的边界上**：流式解压不校验截断（数据静默残缺）、全局预算把合法大包误判成炸弹（整体中止）。这两条不补测试就会以"看着都对"的状态留着。

下一轮必须做的三件事：① 截断 deflate 用 CRC32 交叉校验并补一条失败用例；② 预算改「单条目 + 总预算」两层、超限降级为跳过而非中止；③ EOCD 定位加 commentLen 自校验。剩下的 12 条一般项按序清即可。
