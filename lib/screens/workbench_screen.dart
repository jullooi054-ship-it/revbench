import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../theme.dart';
import '../models.dart';
import '../services/analyzer.dart';

AnalysisResult _analyzeEntry(String path) => analyzeEntry(path);

class WorkbenchScreen extends StatefulWidget {
  const WorkbenchScreen({super.key});
  @override
  State<WorkbenchScreen> createState() => _WorkbenchScreenState();
}

class _WorkbenchScreenState extends State<WorkbenchScreen> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _search = TextEditingController();
  final _disasmScroll = ScrollController();
  final _jumpCtrl = TextEditingController();
  final _log = <String>['就绪 ｜ 选择一个 APK / 砸壳 IPA / Mach-O 开始'];
  Analysis? _a;
  bool _loading = false;
  int _tab = 0;
  List<AsmInsn> _disasm = [];
  List<CfgNode> _cfg = [];
  int _hexPage = 0;
  bool _showLog = false;
  int _selectedAddr = -1; // 当前选中行地址，-1 表示无选中

  static const _tabs = ['反汇编', '函数', '字符串', 'Hex', 'CFG'];
  static const _perLine = 16;
  static const _hexRowsPerPage = 20;
  static const _rowH = 32.0; // 行内容实际高度约 31，留 1px 余量防裁字

  @override
  void dispose() { _search.dispose(); _disasmScroll.dispose(); _jumpCtrl.dispose(); super.dispose(); }

  void _say(String s) {
    if (!mounted) return;
    setState(() {
      _log.add(s);
      if (_log.length > 200) _log.removeRange(0, _log.length - 200); // 环形上限
    });
  }

  Future<void> _pick() async {
    final res = await FilePicker.platform.pickFiles(withData: false, type: FileType.any);
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;
    if (f.path == null) { _say('无法取得文件路径（请选本地文件）'); return; }
    setState(() => _loading = true);
    _say('后台解析 ${f.name} …');
    try {
      final r = await compute(_analyzeEntry, f.path!);
      setState(() {
        _a = r.analysis;
        _disasm = r.disasm;
        _cfg = r.cfg;
        _hexPage = 0;
        _loading = false;
        _tab = 0;
        _selectedAddr = -1; // 换样本要清掉上一份的高亮
      });
      _say('完成：${r.analysis.arch}，${r.disasm.length} 条指令，${r.analysis.functions.length} 函数/符号，${r.cfg.length} 块');
      for (final n in r.analysis.notes) {
        _say(n); // 跳过了什么、为什么跳过，别让用户对着空列表猜
      }
    } catch (e) {
      setState(() => _loading = false);
      _say('解析失败：$e');
    }
  }

  void _jumpTo(int addr) {
    if (_disasm.isEmpty) { _say('无指令可跳转'); return; }
    int idx = _disasm.indexWhere((e) => e.addr >= addr);
    if (idx < 0) idx = _disasm.length - 1;
    setState(() {
      _tab = 0;
      // 搜索过滤生效时列表下标与全量下标不一致，跳转前先清空过滤
      _search.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disasmScroll.hasClients) {
        final target = (idx * _rowH - 120).clamp(0.0, _disasmScroll.position.maxScrollExtent);
        _disasmScroll.jumpTo(target);
      }
    });
    _say('跳转到 0x${addr.toRadixString(16)}');
  }

  void _promptJump() {
    _jumpCtrl.clear();
    showDialog(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.bg2,
      title: const Text('跳转到地址', style: TextStyle(color: AppColors.h1)),
      content: TextField(
        controller: _jumpCtrl,
        autofocus: true,
        style: const TextStyle(color: AppColors.body, fontFamily: 'monospace'),
        decoration: const InputDecoration(hintText: '如 401000 或 0x401000', hintStyle: TextStyle(color: AppColors.sub)),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消', style: TextStyle(color: AppColors.sub))),
        TextButton(onPressed: () {
          final raw = _jumpCtrl.text.trim().replaceFirst('0x', '');
          final v = int.tryParse(raw, radix: 16);
          Navigator.pop(ctx);
          if (v != null) _jumpTo(v);
        }, child: const Text('跳转', style: TextStyle(color: AppColors.accent))),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      endDrawer: _regDrawer(),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.bg1, AppColors.bg2]),
        ),
        child: SafeArea(
          child: Column(children: [
            _topBar(),
            if (_a != null) _infoBar(),
            if (_a != null) _tabBar(),
            Expanded(child: _main()),
            if (_showLog) _logBar(),
            _bottomBar(),
          ]),
        ),
      ),
    );
  }

  // 玻璃拟态卡片：半透明底 + blur12 + 描边 + 轻阴影
  Widget _glass({required Widget child, EdgeInsets? pad}) => Container(
    margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(16),
      boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 8, offset: Offset(0, 4))],
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: pad ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: child,
        ),
      ),
    ),
  );

  Widget _pill(String t, VoidCallback onTap, {bool filled = false}) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: filled ? AppColors.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: filled ? AppColors.accent : AppColors.cardBorder),
      ),
      child: Text(t, style: TextStyle(color: filled ? AppColors.onAccent : AppColors.body, fontSize: 13, fontWeight: FontWeight.w600)),
    ),
  );

  Widget _topBar() => _glass(child: Row(children: [
    const Text('逆向工作台', style: TextStyle(color: AppColors.h1, fontSize: 18, fontWeight: FontWeight.w600)),
    const Spacer(),
    if (_loading) const Padding(
      padding: EdgeInsets.only(right: 8),
      child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent)),
    ),
    _pill('导入', _pick, filled: true),
    const SizedBox(width: 8),
    GestureDetector(
      onTap: () => _scaffoldKey.currentState?.openEndDrawer(),
      child: const Icon(Icons.developer_board, color: AppColors.sub, size: 22),
    ),
  ]));

  Widget _infoBar() {
    final a = _a!;
    final mm = (a.size / 1048576).toStringAsFixed(1);
    return _glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${a.title} · ${a.arch} · ${mm}MB',
        style: const TextStyle(color: AppColors.h1, fontSize: 13, fontFamily: 'monospace')),
      const SizedBox(height: 3),
      Text('${a.modules.length} 模块 ｜ ${a.functions.length} 函数/符号 ｜ ${a.strings.length} 字符串',
        style: const TextStyle(color: AppColors.sub, fontSize: 12)),
    ]));
  }

  Widget _tabBar() => Container(
    height: 34,
    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _tabs.length,
      separatorBuilder: (_, __) => const SizedBox(width: 8),
      itemBuilder: (_, i) {
        final on = i == _tab;
        return GestureDetector(
          onTap: () => setState(() => _tab = i),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: on ? AppColors.accent : AppColors.card,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: on ? AppColors.accent : AppColors.cardBorder),
            ),
            child: Text(_tabs[i], style: TextStyle(color: on ? AppColors.onAccent : AppColors.body, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        );
      },
    ),
  );

  Widget _main() {
    if (_a == null) {
      return Center(child: Text(_loading ? '解析中…（后台 isolate，界面不卡）' : '点右上「导入」选一个 APK / 砸壳 IPA / Mach-O',
        style: const TextStyle(color: AppColors.sub)));
    }
    switch (_tab) {
      case 0: return _disasmView();
      case 1: return _funcView();
      case 2: return _strView();
      case 3: return _hexView();
      default: return _cfgView();
    }
  }

  String get _q => _search.text.trim().toLowerCase();

  Widget _rowBox({required Widget child, bool hi = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: hi ? AppColors.selBg : Colors.transparent,
      border: hi ? const Border(left: BorderSide(color: AppColors.accent, width: 2)) : null,
    ),
    child: child,
  );

  Widget _disasmView() {
    if (_disasm.isEmpty) {
      return Center(child: Text(
        _a!.text == null ? '无 arm64 代码段，无法反汇编' : '架构=${_a!.arch}，本版仅 arm64',
        style: const TextStyle(color: AppColors.sub)));
    }
    final list = _q.isEmpty ? null : _disasm.where((e) => e.text.toLowerCase().contains(_q) || e.addrHex.contains(_q)).toList();
    final data = list ?? _disasm;
    return ListView.builder(
      controller: _disasmScroll,
      itemExtent: _rowH,
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      itemCount: data.length,
      itemBuilder: (_, i) {
        final ins = data[i];
        return GestureDetector(
          onTap: () => setState(() => _selectedAddr = ins.addr),
          child: _rowBox(hi: ins.addr == _selectedAddr, child: Row(children: [
            SizedBox(width: 100, child: FittedBox(alignment: Alignment.centerLeft, fit: BoxFit.scaleDown,
              child: Text(ins.addrHex, style: const TextStyle(color: AppColors.accent2, fontSize: 11, fontFamily: 'monospace')))),
            const SizedBox(width: 6),
            SizedBox(width: 84, child: Text(ins.bytesHex, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.sub, fontSize: 10, fontFamily: 'monospace'))),
            Expanded(child: Text(ins.text, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.body, fontSize: 12, fontFamily: 'monospace'))),
          ])),
        );
      },
    );
  }

  Widget _funcView() {
    if (_a!.functions.isEmpty) {
      return const Center(child: Text('无函数/符号列表（该样本无符号表）', style: TextStyle(color: AppColors.sub)));
    }
    final items = _a!.functions.where((m) => _q.isEmpty || m.name.toLowerCase().contains(_q)).toList();
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (_, i) {
        final fn = items[i];
        return GestureDetector(
          onTap: () {
            if (fn.hasAddr && _disasm.isNotEmpty) {
              setState(() => _selectedAddr = fn.addr);
              _jumpTo(fn.addr);
            } else {
              _say('「${fn.name}」无地址（dex 方法），无法跳转反汇编');
            }
          },
          child: _rowBox(hi: fn.hasAddr && fn.addr == _selectedAddr, child: Row(children: [
            Expanded(child: Text(fn.name, style: const TextStyle(color: AppColors.body, fontSize: 12, fontFamily: 'monospace'))),
            if (fn.hasAddr) Text('0x${fn.addr.toRadixString(16)}', style: const TextStyle(color: AppColors.accent2, fontSize: 10, fontFamily: 'monospace')),
            const SizedBox(width: 6),
            Icon(fn.hasAddr ? Icons.arrow_forward : Icons.remove, size: 14, color: AppColors.sub),
          ])),
        );
      },
    );
  }

  Widget _strView() {
    if (_a!.strings.isEmpty) {
      return const Center(child: Text('无字符串', style: TextStyle(color: AppColors.sub)));
    }
    final items = _a!.strings.where((s) => _q.isEmpty || s.toLowerCase().contains(_q)).toList();
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (_, i) => _rowBox(child: Text(items[i], style: const TextStyle(color: AppColors.body, fontSize: 12, fontFamily: 'monospace'))),
    );
  }

  Widget _hexView() {
    final bytes = _a!.rawPrimary;
    if (bytes.isEmpty) return const Center(child: Text('无数据', style: TextStyle(color: AppColors.sub)));
    final total = bytes.length;
    final lines = (total / _perLine).ceil();
    final pages = (lines / _hexRowsPerPage).ceil();
    final startLine = _hexPage * _hexRowsPerPage;
    final rowCount = (lines - startLine).clamp(0, _hexRowsPerPage);
    return Column(children: [
      Expanded(child: ListView.builder(
        itemCount: rowCount,
        itemBuilder: (_, idx) {
          final line = startLine + idx;
          final off = line * _perLine;
          final end = (off + _perLine).clamp(0, total);
          final slice = bytes.sublist(off, end);
          final hex = slice.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ').padRight(_perLine * 3 - 1);
          final ascii = slice.map((b) => (b >= 32 && b < 127) ? String.fromCharCode(b) : '.').join();
          return _rowBox(child: Row(children: [
            SizedBox(width: 70, child: Text('0x${off.toRadixString(16).padLeft(8, '0')}', style: const TextStyle(color: AppColors.accent2, fontSize: 10, fontFamily: 'monospace'))),
            Expanded(child: Text(hex, style: const TextStyle(color: AppColors.body, fontSize: 10, fontFamily: 'monospace'))),
            Text(ascii, style: const TextStyle(color: AppColors.sub, fontSize: 10, fontFamily: 'monospace')),
          ]));
        },
      )),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(children: [
          Expanded(child: Text('${_a!.primaryName}  第 ${_hexPage + 1}/$pages 页', overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.sub, fontSize: 11))),
          _pill('上一页', () => setState(() => _hexPage = (_hexPage - 1).clamp(0, pages - 1))),
          const SizedBox(width: 8),
          _pill('下一页', () => setState(() => _hexPage = (_hexPage + 1).clamp(0, pages - 1))),
        ]),
      ),
    ]);
  }

  Widget _cfgView() {
    if (_cfg.isEmpty) {
      return const Center(child: Text('无基本块可构建控制流图（需先有 arm64 反汇编）', style: TextStyle(color: AppColors.sub)));
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      itemCount: _cfg.length,
      itemBuilder: (_, i) {
        final n = _cfg[i];
        final succ = n.succ.isEmpty ? '（出口/返回）' : n.succ.map((s) => '0x${s.toRadixString(16)}').join(', ');
        return _rowBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('块 #${i + 1}  0x${n.start.toRadixString(16)}', style: const TextStyle(color: AppColors.accent2, fontSize: 12, fontFamily: 'monospace', fontWeight: FontWeight.w600)),
          Text('→ 后继: $succ', style: const TextStyle(color: AppColors.body, fontSize: 11, fontFamily: 'monospace')),
        ]));
      },
    );
  }

  Widget _logBar() => Container(
    height: 64,
    margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.cardBorder)),
    child: ListView(
      reverse: true,
      children: _log.take(40).map((l) => Text(l, style: const TextStyle(color: AppColors.sub, fontSize: 11, fontFamily: 'monospace'))).toList(),
    ),
  );

  Widget _bottomBar() => Container(
    margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
    child: Column(children: [
      Row(children: [
        Expanded(child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: const Color(0x0DFFFFFF), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.cardBorder)),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: AppColors.body, fontSize: 13),
            decoration: const InputDecoration(border: InputBorder.none, hintText: '搜索函数 / 符号 / 地址…', hintStyle: TextStyle(color: AppColors.sub, fontSize: 13)),
          ),
        )),
        const SizedBox(width: 8),
        _pill('跳转', _promptJump, filled: true),
        const SizedBox(width: 8),
        _pill(_showLog ? '收起' : '日志', () => setState(() => _showLog = !_showLog)),
      ]),
      const SizedBox(height: 6),
      Container(
        height: 32,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: const Color(0x0DFFFFFF), borderRadius: BorderRadius.circular(8)),
        child: Text(
          _a == null ? '就绪 ｜ 未加载 ｜ 离线' : '就绪 ｜ ${_a!.arch} ｜ ${_disasm.length} 行 ｜ ${_cfg.length} 块 ｜ 离线',
          style: const TextStyle(color: AppColors.sub, fontSize: 11),
        ),
      ),
    ]),
  );

  Widget _regDrawer() {
    final bytes = _a?.rawPrimary ?? Uint8List(0);
    final n = bytes.length.clamp(0, 128);
    return Drawer(
      backgroundColor: AppColors.bg2,
      child: SafeArea(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('内存 / 寄存器', style: TextStyle(color: AppColors.h1, fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text('静态分析无实时寄存器（需动态调试，二期）。以下是主模块前 128 字节内存快照：', style: TextStyle(color: AppColors.sub, fontSize: 12)),
          const SizedBox(height: 10),
          Expanded(child: n == 0
            ? const Text('无数据', style: TextStyle(color: AppColors.sub))
            : ListView.builder(
                itemCount: (n / 16).ceil(),
                itemBuilder: (_, idx) {
                  final off = idx * 16;
                  final end = (off + 16).clamp(0, n);
                  final slice = bytes.sublist(off, end);
                  final hex = slice.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
                  return Text('0x${off.toRadixString(16).padLeft(4, '0')}  $hex',
                    style: const TextStyle(color: AppColors.body, fontSize: 11, fontFamily: 'monospace'));
                },
              )),
        ]),
      )),
    );
  }
}
