# revbench · UI 定稿（S3）

> 本文件是 S3 的 UI 定稿稿。两张图与 `lib/screens/workbench_screen.dart`、`lib/theme.dart` 的实现一一对应：
> 分区、层级、间距按线框，配色/圆角/阴影/字级按材质稿。
> 结论：**UI 定稿**（深色玻璃拟态 + 青绿 #2dd4bf，主色 `AppColors.accent`，强调 `AppColors.accent2` #22d3ee）。

## 图 1 · 功能分区线框（灰阶）

```svg
<svg xmlns="http://www.w3.org/2000/svg" width="375" height="812" viewBox="0 0 375 812" font-family="system-ui,-apple-system,'PingFang SC',sans-serif">
  <rect width="375" height="812" fill="#f5f5f5"/>
  <!-- ① 顶栏 -->
  <rect x="12" y="12" width="351" height="52" rx="16" fill="#ffffff" stroke="#d0d0d0"/>
  <text x="28" y="44" font-size="16" font-weight="600" fill="#333">逆向工作台</text>
  <rect x="243" y="24" width="66" height="28" rx="14" fill="#e8e8e8" stroke="#c0c0c0"/>
  <text x="262" y="43" font-size="13" fill="#333">导入</text>
  <rect x="323" y="28" width="22" height="20" rx="4" fill="none" stroke="#999"/>
  <text x="12" y="78" font-size="9" fill="#999">① 顶栏：标题 / 导入 / 侧栏</text>
  <!-- ② 信息条 -->
  <rect x="12" y="84" width="351" height="46" rx="16" fill="#ffffff" stroke="#d0d0d0"/>
  <text x="28" y="104" font-size="13" fill="#333">com.example.app · arm64 · 24.5MB</text>
  <text x="28" y="120" font-size="11" fill="#888">3 模块 ｜ 1284 函数/符号 ｜ 5621 字符串</text>
  <text x="12" y="144" font-size="9" fill="#999">② 信息条：包名/架构/体积 + 模块/函数/字符串计数</text>
  <!-- ③ 标签栏 -->
  <rect x="12" y="152" width="66" height="30" rx="15" fill="#333"/>
  <text x="26" y="172" font-size="12" fill="#fff">反汇编</text>
  <rect x="86" y="152" width="56" height="30" rx="15" fill="#fff" stroke="#d0d0d0"/>
  <text x="102" y="172" font-size="12" fill="#333">函数</text>
  <rect x="150" y="152" width="66" height="30" rx="15" fill="#fff" stroke="#d0d0d0"/>
  <text x="164" y="172" font-size="12" fill="#333">字符串</text>
  <rect x="224" y="152" width="52" height="30" rx="15" fill="#fff" stroke="#d0d0d0"/>
  <text x="240" y="172" font-size="12" fill="#333">Hex</text>
  <rect x="284" y="152" width="52" height="30" rx="15" fill="#fff" stroke="#d0d0d0"/>
  <text x="300" y="172" font-size="12" fill="#333">CFG</text>
  <text x="12" y="196" font-size="9" fill="#999">③ 标签栏：五个视图，横滑</text>
  <!-- ④ 主区：反汇编三列 -->
  <rect x="12" y="204" width="351" height="452" rx="16" fill="#ffffff" stroke="#d0d0d0"/>
  <line x1="12" y1="240" x2="363" y2="240" stroke="#e6e6e6"/>
  <text x="22" y="226" font-size="10" fill="#888">地址</text>
  <text x="128" y="226" font-size="10" fill="#888">机器码</text>
  <text x="222" y="226" font-size="10" fill="#888">汇编</text>
  <text x="22" y="262" font-size="11" fill="#333">0x100001000</text>
  <text x="128" y="262" font-size="10" fill="#666">20 00 40 39</text>
  <text x="222" y="262" font-size="11" fill="#333">ldrb w0, [x1]</text>
  <rect x="12" y="274" width="351" height="28" fill="#ededed"/>
  <text x="22" y="292" font-size="11" fill="#333">0x100001004</text>
  <text x="128" y="292" font-size="10" fill="#666">c0 03 5f d6</text>
  <text x="222" y="292" font-size="11" fill="#333">ret</text>
  <text x="22" y="322" font-size="11" fill="#333">0x100001008</text>
  <text x="128" y="322" font-size="10" fill="#666">1f 20 03 d5</text>
  <text x="222" y="322" font-size="11" fill="#333">nop</text>
  <text x="22" y="352" font-size="11" fill="#333">0x10000100c</text>
  <text x="128" y="352" font-size="10" fill="#666">a9 bf 7b fd</text>
  <text x="222" y="352" font-size="11" fill="#333">stp x29, x30, [sp, #-16]!</text>
  <text x="22" y="382" font-size="11" fill="#333">0x100001010</text>
  <text x="128" y="382" font-size="10" fill="#666">b4 00 06 60</text>
  <text x="222" y="382" font-size="11" fill="#333">cbz x0, 0x10000101c</text>
  <text x="12" y="668" font-size="9" fill="#999">④ 主区：当前标签的列表（三列等宽，行高 32，选中行左侧 2px 强调条）</text>
  <!-- ⑤ 底栏 -->
  <rect x="12" y="676" width="238" height="40" rx="12" fill="#fafafa" stroke="#d0d0d0"/>
  <text x="26" y="701" font-size="13" fill="#999">搜索函数 / 符号 / 地址…</text>
  <rect x="258" y="676" width="50" height="40" rx="12" fill="#333"/>
  <text x="270" y="701" font-size="13" fill="#fff">跳转</text>
  <rect x="316" y="676" width="47" height="40" rx="12" fill="#e8e8e8" stroke="#c0c0c0"/>
  <text x="326" y="701" font-size="13" fill="#333">日志</text>
  <rect x="12" y="724" width="351" height="32" rx="8" fill="#fafafa" stroke="#e0e0e0"/>
  <text x="24" y="745" font-size="11" fill="#888">就绪 ｜ arm64 ｜ 20000 行 ｜ 1284 块 ｜ 离线</text>
  <text x="12" y="774" font-size="9" fill="#999">⑤ 底栏：搜索 / 跳转 / 日志开关 + 状态条</text>
  <text x="12" y="796" font-size="9" fill="#999">⑥ 侧栏（右滑）：内存 / 寄存器，前 128 字节快照，静态分析无实时寄存器</text>
</svg>
```

## 图 2 · 材质稿（深色玻璃 + 青绿 #2dd4bf）

```svg
<svg xmlns="http://www.w3.org/2000/svg" width="375" height="812" viewBox="0 0 375 812" font-family="system-ui,-apple-system,'PingFang SC',sans-serif">
  <defs>
    <linearGradient id="bgGrad" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#0B0F14"/>
      <stop offset="1" stop-color="#121821"/>
    </linearGradient>
    <style>
      .card{fill:rgba(255,255,255,0.06);stroke:rgba(255,255,255,0.10);stroke-width:1}
      .h1{fill:#F5F7FF;font-size:16px;font-weight:600}
      .body{fill:#C9D1E6;font-size:12px}
      .sub{fill:#8B93A7;font-size:11px}
      .mono{font-family:ui-monospace,SFMono-Regular,Menlo,monospace}
      .accent{fill:#2DD4BF}
      .accent2{fill:#22D3EE}
      .onaccent{fill:#05131A;font-size:13px;font-weight:600}
    </style>
  </defs>
  <rect width="375" height="812" fill="url(#bgGrad)"/>
  <!-- 顶栏 -->
  <rect class="card" x="12" y="12" width="351" height="52" rx="16"/>
  <text class="h1" x="28" y="44">逆向工作台</text>
  <rect x="243" y="24" width="66" height="28" rx="14" fill="#2DD4BF"/>
  <text class="onaccent" x="262" y="43">导入</text>
  <rect x="325" y="30" width="18" height="16" rx="3" fill="none" stroke="#8B93A7" stroke-width="1.5"/>
  <rect x="329" y="34" width="10" height="8" rx="2" fill="#8B93A7"/>
  <!-- 信息条 -->
  <rect class="card" x="12" y="70" width="351" height="46" rx="16"/>
  <text class="mono" x="28" y="90" fill="#F5F7FF" font-size="13">com.example.app · arm64 · 24.5MB</text>
  <text class="sub" x="28" y="106">3 模块 ｜ 1284 函数/符号 ｜ 5621 字符串</text>
  <!-- 标签栏 -->
  <rect x="12" y="124" width="66" height="30" rx="15" fill="#2DD4BF"/>
  <text x="26" y="144" fill="#05131A" font-size="12" font-weight="600">反汇编</text>
  <rect class="card" x="86" y="124" width="56" height="30" rx="15"/>
  <text class="body" x="102" y="144">函数</text>
  <rect class="card" x="150" y="124" width="66" height="30" rx="15"/>
  <text class="body" x="164" y="144">字符串</text>
  <rect class="card" x="224" y="124" width="52" height="30" rx="15"/>
  <text class="body" x="240" y="144">Hex</text>
  <rect class="card" x="284" y="124" width="52" height="30" rx="15"/>
  <text class="body" x="300" y="144">CFG</text>
  <!-- 主区：反汇编三列 -->
  <rect class="card" x="12" y="164" width="351" height="480" rx="16"/>
  <text class="sub" x="24" y="188">地址</text>
  <text class="sub" x="130" y="188">机器码</text>
  <text class="sub" x="222" y="188">汇编</text>
  <line x1="20" y1="198" x2="355" y2="198" stroke="rgba(255,255,255,0.08)"/>
  <rect x="12" y="204" width="351" height="32" fill="rgba(45,212,191,0.16)"/>
  <rect x="12" y="204" width="2" height="32" fill="#2DD4BF"/>
  <text class="mono accent2" x="24" y="225" font-size="11">0x100001000</text>
  <text class="mono sub" x="130" y="225" font-size="10">20 00 40 39</text>
  <text class="mono body" x="222" y="225">ldrb w0, [x1]</text>
  <text class="mono accent2" x="24" y="257" font-size="11">0x100001004</text>
  <text class="mono sub" x="130" y="257" font-size="10">c0 03 5f d6</text>
  <text class="mono body" x="222" y="257">ret</text>
  <text class="mono accent2" x="24" y="289" font-size="11">0x100001008</text>
  <text class="mono sub" x="130" y="289" font-size="10">1f 20 03 d5</text>
  <text class="mono body" x="222" y="289">nop</text>
  <text class="mono accent2" x="24" y="321" font-size="11">0x10000100c</text>
  <text class="mono sub" x="130" y="321" font-size="10">a9 bf 7b fd</text>
  <text class="mono body" x="222" y="321">stp x29, x30, [sp, #-16]!</text>
  <text class="mono accent2" x="24" y="353" font-size="11">0x100001010</text>
  <text class="mono sub" x="130" y="353" font-size="10">b4 00 06 60</text>
  <text class="mono body" x="222" y="353">cbz x0, 0x10000101c</text>
  <text class="mono accent2" x="24" y="385" font-size="11">0x100001014</text>
  <text class="mono sub" x="130" y="385" font-size="10">fd 7b c1 a8</text>
  <text class="mono body" x="222" y="385">ldp x29, x30, [sp], #16</text>
  <!-- 底栏 -->
  <rect x="12" y="656" width="238" height="40" rx="12" fill="rgba(255,255,255,0.05)" stroke="rgba(255,255,255,0.10)"/>
  <text class="sub" x="26" y="681" font-size="13">搜索函数 / 符号 / 地址…</text>
  <rect x="258" y="656" width="50" height="40" rx="12" fill="#2DD4BF"/>
  <text class="onaccent" x="270" y="681">跳转</text>
  <rect class="card" x="316" y="656" width="47" height="40" rx="12"/>
  <text class="body" x="326" y="681">日志</text>
  <rect x="12" y="704" width="351" height="32" rx="8" fill="rgba(255,255,255,0.05)"/>
  <text class="sub" x="24" y="725">就绪 ｜ arm64 ｜ 20000 行 ｜ 1284 块 ｜ 离线</text>
  <!-- 侧栏抽屉示意 -->
  <rect x="0" y="0" width="375" height="812" fill="rgba(11,15,20,0.55)"/>
  <rect x="195" y="0" width="180" height="812" fill="#121821" stroke="rgba(255,255,255,0.10)"/>
  <text class="h1" x="211" y="40" font-size="15">内存 / 寄存器</text>
  <text class="sub" x="211" y="62" font-size="11">静态分析无实时寄存器</text>
  <text class="sub" x="211" y="78" font-size="11">以下是主模块前 128 字节</text>
  <text class="mono body" x="211" y="102" font-size="10">0x0000  cf fa ed fe 0c 00</text>
  <text class="mono body" x="211" y="120" font-size="10">0x0006  00 00 02 00 00 00</text>
  <text class="mono body" x="211" y="138" font-size="10">0x000c  10 00 00 00 00 00</text>
  <text class="mono body" x="211" y="156" font-size="10">0x0012  00 00 00 00 00 00</text>
</svg>
```

## 规格摘要（实现即按此）

| 项 | 值 |
|---|---|
| 背景 | 线性渐变 `#0B0F14` → `#121821` |
| 卡片 | `rgba(255,255,255,.06)` + 描边 `rgba(255,255,255,.10)`，圆角 16，`BackdropFilter` blur 12，阴影 `0x59000000 / 8 / (0,4)` |
| 主色 | 青绿 `#2DD4BF`（`AppColors.accent`），强调 `#22D3EE` |
| 选中行 | 底色 `rgba(45,212,191,.16)` + 左侧 2px 青绿竖条 |
| 字级 | 标题 18/600，正文 12~13，等宽列 10~11（monospace），提示 11 |
| 行高 | 反汇编行 `itemExtent = 32`（内容实际 31，留 1px 防裁字） |
| 胶囊 | 圆角 999，选中填充主色、文字 `#05131A` |
| 底栏 | 搜索框 + 跳转（主色填充）+ 日志开关 + 状态条 |
