# S5 审查报告 · 第 4 轮（审查官 B）

> 审查对象：`D:\123\revbench`（Flutter 手机逆向工作台）。与审查官 A 独立作业。
> 本报告全部结论基于真跑：`flutter analyze`、`flutter test`、自建探针 `test/_b_probe_test.dart`（留档作证）、40 万随机指令字 + capstone 5.0.7 第三方对照。
> 探针文件：`test/_b_probe_test.dart`（保留）、`test/_b_fuzz_test.dart` + `_b_fuzz_dump.txt`（保留）、`_bpy/_cmp.py`（capstone 对照脚本）。

## 🔎 审查报告 · 第 4 轮（审查官 B）

### 裁决：❌ 不通过

### 环境与命令（本机真跑）

```
powershell -NoProfile -ExecutionPolicy Bypass -File _tools\fl.ps1 analyze
  → 0 error / 0 warning（项目代码）；28 条提示全部来自 3 条 material.dart 弃用 info
    + 另一位审查官 A 的临时探针文件（audit_probe*.dart）的 lint，非本工程问题
powershell -NoProfile -ExecutionPolicy Bypass -File _tools\fl.ps1 test
  → 项目自身 32 条测试全部通过；失败项 3 个全部来自 A 的中间探针
    （audit_probe3_test.dart 编译失败、audit_probe2_test.dart X-7 断言失败、
     aarch64_test.dart 受多文件编译器崩溃影响的 loading 报错，其 17 条用例实际全过）
flutter test test/_b_probe_test.dart → 探针 11 条全部跑出结果（见下）
flutter test test/_b_fuzz_test.dart  → 402048 行解码 dump
python _bpy/_cmp.py                  → capstone 对照统计
```

### 问题清单

| # | 级别 | 维度 | 问题 | 位置 | 复现/证据 | 修复建议 |
|---|---|---|---|---|---|---|
| B1 | 🔴 严重 | 反汇编正确性 | **CMP/CMN 立即数全部错渲染成 `subs/adds sp`**。ADD/SUB immediate 对 31 号寄存器的语义按 S 位区分：S=0 是 SP，S=1 是 ZR（CMP 即 SUBS Rd=ZR）。实现无条件用 `_rsp`，把每一条 `cmp` 打成 `subs sp`、每一条 `cmn` 打成 `adds sp`，CMP 是 AArch64 最高频指令之一，反汇编主功能正确性受损 | `lib/services/aarch64.dart:60`（`_rsp(rd, sf)` 未按 `s` 分支） | 探针 B-1 实测：`0xF100401F → subs sp, x0, #16`（应为 cmp x0, #16）；`0xB100401F → adds sp, x0, #16`（应为 cmn）；`0x7100001F → subs wsp, w0, #0`（应为 cmp w0, #0）。对照项 `0xD10043FF → sub sp, sp, #16` 输出正确（S=0 语义对）。capstone 对照佐证：`subs→cmp` 88 条、`adds→cmn` 95 条 | 按 S 位选寄存器名：`final rdn = s == 1 ? _r(rd, sf) : _rsp(rd, sf)`（Rn 同理），再把 Rd=ZR 的 subs/adds 折叠为 cmp/cmn 别名 |
| B2 | 🔴 严重 | 数据完整性 | **截断的 deflate 流静默返回半截数据**。`_inflate` 喂完声明的 compSize 后直接 `dec.close()`，不校验 inflate 是否真正到达流末尾；dart:io 的 raw inflate 对输入不足不抛。APK 的 .so/.dex/manifest 被截断时静默拿半截字节去解析，用户毫无提示，还可能解析出错误结果 | `lib/services/zip_reader.dart:200-215`（`dec.close()` 后无完整性校验） | 探针 B-4：200000 字节内容，压缩流砍尾 8 字节，central compSize 与截断后长度一致 → 输出 `无异常，返回 193760 字节 → 静默半截=true`。预期是抛 `ZipFormatException`（brief 第 2 点的验收口径） | 在 sink 里记录 `dec.close()` 的返回/状态，或改为转换完检查 `ZLibDecoder` 的 `converter` 是否完成；最简单可靠：收尾后再喂 1 字节哨兵或改用 `ZLibDecoder().bind()` 流并监听 done 事件，未 done 即抛 |
| B3 | 🔴 严重 | 体验/误伤 | **UnzipBudget 全包共用，正常大 APK 被误判成 zip 炸弹**。manifest/.so/dex/IPA 候选共用一个 200MB 预算，`.so` 循环逐条全量解压（含非 arm64 的 .so），多 ABI 大 App 解压总量轻松超过 200MB → `_tryExtract` 对 `ZipBombException` 是 rethrow（analyzer.dart:241-242）→ 整个分析以「疑似 zip 炸弹，已中止」失败 | `lib/services/analyzer.dart:118`（单一预算）、`:140-155`（逐 .so 全量解压后才判 machine）、`:238-248` | 探针 B-5：合法 zip 内 `lib/x86_64/liba.so`（180MB）+ `lib/arm64-v8a/libb.so`（30MB）→ `异常类型=ZipBombException 消息=实际解压已超过 200MB 上限，疑似 zip 炸弹，已中止` | .so 先解压前 4KB 读 ELF 头 e_machine 做预筛（只在 arm64 时才全量解压）；预算按阶段/条目分段（单条目上限 + 全包上限），可选条目超限时降级为跳过+日志，主模块超限才报错 |
| B4 | 🟡 一般 | 反汇编正确性 | **MADD 分支把 smulh/umulh/smaddl/umaddl/smsubl/umsubl 整族打成 mul/madd/msub**。分支只看 bit15 与 Ra==31，不检查 bits 15-10 的操作码 | `lib/services/aarch64.dart:81-87` | 探针 B-3：`smulh x0,x1,x2 (0x9B027C20) → mul x0, x1, x2`。capstone 对照：`madd→smulh` 116、`msub→smsubl` 108、`madd→umulh` 102、`msub→umsubl` 100、`madd→smaddl` 83、`madd→umaddl` 75 | 按 bits 15-10 分派：000000=MADD/000001?（保留）→0000+op 组合逐项映射（smaddl=010101、umaddl=010101…按 ARM ARM 表），Ra=31 且 opcode=000000 才折叠 mul |
| B5 | 🟡 一般 | 反汇编正确性 | **prfm 两个问题**：① size=2 opc=3 编码域（0xB9C00020-class）被解成 prfm，capstone 5.0.7 判该域为未分配；② 合法 prfm 缺 prfop 操作数，输出 `prfm [x1]`。且 `test/aarch64_test.dart:45-49` 把这两个错误输出**固化成期望断言**（测试自己骗自己） | `lib/services/aarch64.dart:98,109`；`test/aarch64_test.dart:46-47` | 探针 B-3：`0xF9800020 → prfm [x1]`（应为 prfm pldl1keep, [x1]）；capstone 对照：`prfm→(未分配)` 1176 条（0xB9C00000 域）。偏移缩放本身正确：`0xF9804000 → prfm [x0, #128]`（imm12=16×8，符合 ARM ARM「offset 按 8 缩放编码为 offset/8」——brief 对缩放的怀疑不成立） | ① size=2 opc=3 改回 `.word`；② 输出 prfop：把 Rt 按 pldl1keep 等 5 位 prfop 编码映射出操作数；③ 修测试断言 |
| B6 | 🟡 一般 | 反汇编正确性 | **31 号寄存器命名错**：LDR/STR unsigned immediate 的基址寄存器硬编码 `[x$rn]`，rn=31（SP）打成 `[x31]`；Rt=31 打成 `x31/w31`（应为 xzr/wzr）；ADD/SUB shifted register 的 Rd/Rn=31（SP）打成 x31；cbz Rt=31 打成 w31 | `lib/services/aarch64.dart:93`（`'[x$rn]'` 硬编码）、`:106-110`（Rt 用 `_r`）、`:68`（shifted reg 用 `_r`） | 探针 B-2/B-3：`0xF94003E0 → ldr x0, [x31]`（应 [sp]）；`0xF940041F → ldr x31, [x0, #8]`（应 xzr）；`0xF90023E0 → str x0, [x31, #64]`；`0x3400001F → cbz w31, …`（应 wzr） | 基址位用 `_rsp(rn)`；数据位 Rt=31 时输出 wzr/xzr |
| B7 | 🟡 一般 | 覆盖率 | **高频指令整族回落 .word**：UBFM/SBFM（即 lsl/lsr/asr/lsr 立即数、位域）、LDR literal（PC 相对取常量）、BLR（间接调用）、SDIV/UDIV、LDUR/STUR（prologue 常见）、TBZ/TBNZ 等全部 `.word` | `lib/services/aarch64.dart:132` | 探针 B-3：`0xD63F0220 (blr x17) → .word`、`0x9AC20C00 (udiv) → .word`、`0x131E3C20 (lsl w0,w1,#2 = UBFM) → .word`。capstone 对照全量：capstone 认识而实现 `.word` 的有 70397/402048（17.5%） | 补 UBFM/SBFM/LDR literal/BLR/SDIV/UDIV/LDUR/STUR/TBZ 这九类即可覆盖绝大多数 `.word` |
| B8 | 🟡 一般 | 反汇编正确性 | **STNP/LDNP（mode=10）被当普通 STP/LDP 的 offset 形式输出**，丢 non-temporal 语义；另有 `add→addg` 94 / `sub→subg` 91 条 capstone 对照差异未逐条复核（MTE 指令域） | `lib/services/aarch64.dart:127-129`（mode==1/3 两分支，mode==2 落进 else） | capstone 对照：`stp→stnp` 802、`ldp→ldnp` 729 | mode==2 输出 `stnp/ldnp`；addg/subg 单独补编码类 |
| B9 | 🟡 一般 | zip 健壮性 | **EOCD 扫描不校验注释长度一致性**：从末尾向前取第一个 `PK\x05\x06`，不校验 `eocdAbs+22+commentLen == len`。注释里恰好含 EOCD 签名（zip 套 zip、嵌套压缩数据的注释）且距末尾 ≥22 字节时，正常 zip 被拒 | `lib/services/zip_reader.dart:226-233` | 探针 B-11：注释 64 字节、注释开头为 `50 4B 05 06 …` → `抛出 ZipFormatException: 中央目录大小 0 不合理`。对照：探针 B-6 中签名距末尾 10 字节（<22）时侥幸通过 | 命中签名后校验 `eocdAbs + 22 + _u2(eocdInTail+20) == len`，不一致继续向前扫 |
| B10 | 🟡 一般 | 体验/完整性 | **IPA 候选上限 8 会把第 9 个之后的真主二进制挡掉，零分析**。按路径长度升序试 8 个，超出即放弃 | `lib/services/analyzer.dart:183-186`（`tried >= 8`） | 探针 B-8：9 个短无效候选 + 第 10 位真 FAT Mach-O → `arch=未知 disasm=0 functions=0` | 上限改为预算/字节量控制而非个数；或前 8 个未命中后继续试但每个候选先读 4KB 头预筛 |
| B11 | 🟡 一般 | AXML | **UTF-8 字符串池把「字符数」当「字节数」用**，非 ASCII 字符串截断，包名错误（老 aapt 的 UTF-8 池） | `lib/services/analyzer.dart:327-340`（utf8 分支 `len` 来自第一个变长（charCount），`end = idx + len` 按**字节**截断） | 探针 B-9：UTF-8 池 + `com.测试.app` → `title="com.测试"`（丢 `.app`） | 第二个变长（UTF-16 长度）才是字符数：用 `u16len` 控制解码字符个数而不是字节索引；顺带修 UTF-16 高位长度拼接（`:363-366` 用了 `next<<15 | c0&0x7FFF`，规范是 `(c0&0x7FFF)<<16 | next`，包名长度下不可达） |
| B12 | 🟡 一般 | 资源/防护语义 | **stored 条目在预算/越界检查之前分配 `Uint8List(size)`**，且 `parsers_test.dart:85-95` 的断言「不按伪报值分配内存」与事实不符——实际是分配**之后**才在第一次 `readAt` 越界抛出；预算机制全程未参与。桌面 64 位实测 RSS 无增长（惰性分配），32 位设备分配失败会变成 `OutOfMemoryError`，而 `_tryExtract` 的 `catch (_)` 连 Error 一起吞成静默跳过 | `lib/services/zip_reader.dart:187-188`（`Uint8List(size)` 先行）；`test/parsers_test.dart:85-95`；`lib/services/analyzer.dart:245` | 探针 B-7：compSize 伪报 512MB → `抛出 ZipFormatException: 条目数据区越界`；`budget.used=0`（预算从未被询问）；RSS 增量 0.000MB。S4 报告以该测试证明「不按伪报值分配内存」，证据与代码顺序矛盾 | 分配前先 `budget.consume(min(size, 剩余))` 预检或单条目字节上限（如 ≤ budget 剩余），超限直接抛 ZipBombException；`_tryExtract` 只吞 `ZipFormatException`/`RangeError`，Error 类重抛；改测试名与断言使其真实反映行为 |

### 已核查、未成立（怀疑点排除，不进问题清单）

- **FAT 对齐误伤**：`_looksFat` 的 `off >= headEnd`（headEnd ≤ 648）与真实 FAT 的 4096 对齐（slice 在 0x1000/0x4000）兼容，`fixtures.dart` 的 0x1000 夹具实测通过；`sliceBytes` 的 `abs < base` 对 off==0 的合法 section 为 false，不误伤。
- **PRFM 偏移缩放**：实现按 `imm12 << 3` 缩放，与 ARM ARM「offset 编码为 offset/8」一致，正确（探针 B-3 实测 `#128`）。
- **`_u8`/`_u8le` 的 ≥2^63 负数**：探针 B-10 实测 cdOffset=0x8000000000000000 → `ZipFormatException: 中央目录偏移越界`；全部使用点（z64Off/entriesTotal/cdSize/cdOffset/compSize/localOffset/nValue/shoff）都有 `<0`/`<=0` 拦截，无漏洞路径。
- **ZipReader 资源泄漏**：`openFile` 解析失败路径关闭（zip_reader.dart:140-145），`analyzeEntry` finally 关闭（analyzer.dart:38-42），所有路径覆盖。
- **`_hexView` 0 页 clamp(-1)**：`bytes.isEmpty` 在 workbench_screen.dart:312 提前返回，total≥1 → lines≥1 → pages≥1，`clamp(0, pages-1)` 到不了 -1。
- **`_jumpTo` 空反汇编**：workbench_screen.dart:67 先判 `_disasm.isEmpty` 提示「无指令可跳转」；搜索过滤时 setState 内 `_search.clear()` 后按全量下标滚动，无错位。
- **夹具与解析器同源假设**：`test/fixtures.dart` 的 ZIP（LFH 30B/CD 46B/EOCD 22B/ZIP64 EOCD 56B+locator 20B）、ELF64（shdr 64B/Sym 24B/sh_link）、Mach-O（header 32B/seg 72B/sect 80B/nlist 16B）、AXML（池 28B/attr 20B）逐字段与格式规范核对一致，夹具独立于解析器手写字节，未发现共用错误假设。
- **capstone 全量对照**：402048 条中 mnemonic 一致 301315 条；差异里 `movz/movn→mov`、`mov→orr`、`subs→negs`、`sub→neg`、`ands→tst` 为别名口径差异，非错误。

### 结论

本轮共 0 个致命、3 个严重、9 个一般。

3 个严重（B1 CMP/CMN 错渲染、B2 截断 deflate 静默半截、B3 预算共享误杀正常 APK）全部有可重放探针，按交接单第 3 节的口径修复并补断言后可复验。`test/_b_probe_test.dart`、`test/_b_fuzz_test.dart`、`_b_fuzz_dump.txt`、`_bpy/_cmp.py` 留档作证。
