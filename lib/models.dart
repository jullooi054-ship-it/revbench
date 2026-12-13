import 'dart:typed_data';

class DexMethod {
  final String className;
  final String name;
  final String proto;
  DexMethod(this.className, this.name, this.proto);
  String get sig => '$className->$name$proto';
}

class DexInfo {
  final List<String> strings;
  final List<DexMethod> methods;
  DexInfo(this.strings, this.methods);
}

class AsmInsn {
  final int addr;
  final int word;
  final String text;
  AsmInsn(this.addr, this.word, this.text);
  String get addrHex => '0x${addr.toRadixString(16).padLeft(10, '0')}';
  String get bytesHex => List.generate(4, (i) => ((word >> (i * 8)) & 0xFF).toRadixString(16).padLeft(2, '0')).join(' ');
}

class CodeBlob {
  final int addr;
  final Uint8List bytes;
  CodeBlob(this.addr, this.bytes);
}

/// 一个函数/符号：名字 + 地址（-1 表示无地址，无法跳转，如纯 dex 方法）
class FunctionSym {
  final String name;
  final int addr;
  FunctionSym(this.name, this.addr);
  bool get hasAddr => addr >= 0;
}

class Analysis {
  final String title;
  final String arch;
  final int size;
  final List<String> modules;
  final List<String> strings;
  final List<FunctionSym> functions;
  final CodeBlob? text;
  final Uint8List rawPrimary;
  final String primaryName;

  /// 分析过程中的提示（比如「某条目太大已跳过」），界面日志栏会显示出来，
  /// 免得用户看到空结果却不知道为什么。
  final List<String> notes;

  Analysis({
    required this.title,
    required this.arch,
    required this.size,
    required this.modules,
    required this.strings,
    required this.functions,
    required this.text,
    required this.rawPrimary,
    required this.primaryName,
    this.notes = const [],
  });
}

/// CFG 基本块
class CfgNode {
  final int start;
  final List<int> succ;
  CfgNode(this.start, this.succ);
}

/// 一次分析的完整结果（含反汇编与 CFG，供 compute 后台一次性算完）
class AnalysisResult {
  final Analysis analysis;
  final List<AsmInsn> disasm;
  final List<CfgNode> cfg;
  AnalysisResult(this.analysis, this.disasm, this.cfg);
}
