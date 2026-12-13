import 'dart:typed_data';
import '../models.dart';

// AArch64 反汇编器（覆盖常见整数/分支/访存；未知回落 .word）
List<AsmInsn> disasmAArch64(Uint8List code, int baseAddr, {int max = 40000}) {
  final out = <AsmInsn>[];
  final bd = ByteData.sublistView(code);
  for (int i = 0; i + 4 <= code.length && out.length < max; i += 4) {
    final w = bd.getUint32(i, Endian.little);
    out.add(AsmInsn(baseAddr + i, w, _decode(w, baseAddr + i)));
  }
  return out;
}

String _h(int v, int bits) => '0x${v.toRadixString(16).padLeft((bits + 3) ~/ 4, '0')}';
String _r(int n, int sf) => sf == 1 ? 'x$n' : 'w$n';
String _rsp(int n, int sf) => n == 31 ? (sf == 1 ? 'sp' : 'wsp') : _r(n, sf);
String _rz(int n, int sf) => n == 31 ? (sf == 1 ? 'xzr' : 'wzr') : _r(n, sf);
String _sh(int t) => ['lsl', 'lsr', 'asr', 'ror'][t & 3];
const _conds = ['eq','ne','hs','lo','mi','pl','vs','vc','hi','ls','ge','lt','gt','le','al','nv'];

String _decode(int w, int addr) {
  if (w == 0xD503201F) return 'nop';
  if ((w & 0xFFFFFC1F) == 0xD65F0000) { final rn = (w >> 5) & 0x1F; return rn == 30 ? 'ret' : 'ret x$rn'; }
  if ((w & 0xFFFFFC1F) == 0xD61F0000) { return 'br x${(w >> 5) & 0x1F}'; }
  if ((w & 0xFFFFFC1F) == 0xD63F0000) { return 'blr x${(w >> 5) & 0x1F}'; }
  if ((w & 0x7C000000) == 0x14000000) {
    final op = (w >> 31) & 1;
    int imm = w & 0x03FFFFFF;
    if ((imm & 0x02000000) != 0) imm -= 0x04000000;
    return '${op == 1 ? 'bl' : 'b'} ${_h(addr + (imm << 2), 64)}';
  }
  if ((w & 0xFF000010) == 0x54000000) {
    int imm = (w >> 5) & 0x7FFFF;
    if ((imm & 0x40000) != 0) imm -= 0x80000;
    return 'b.${_conds[w & 0xF]} ${_h(addr + (imm << 2), 64)}';
  }
  if ((w & 0x7E000000) == 0x34000000) {
    final sf = (w >> 31) & 1, op = (w >> 24) & 1, rt = w & 0x1F;
    int imm = (w >> 5) & 0x7FFFF;
    if ((imm & 0x40000) != 0) imm -= 0x80000;
    return '${op == 1 ? 'cbnz' : 'cbz'} ${_r(rt, sf)}, ${_h(addr + (imm << 2), 64)}';
  }
  if ((w & 0x1F000000) == 0x10000000) { // ADR / ADRP
    final op = (w >> 31) & 1, rd = w & 0x1F;
    int imm = (((w >> 5) & 0x7FFFF) << 2) | ((w >> 29) & 3);
    if ((imm & (1 << 20)) != 0) imm -= (1 << 21);
    final target = op == 1 ? ((addr & ~0xFFF) + (imm << 12)) : (addr + imm);
    return '${op == 1 ? 'adrp' : 'adr'} x$rd, ${_h(target, 64)}';
  }
  if ((w & 0x1F800000) == 0x12800000) { // MOVN/MOVZ/MOVK
    final sf = (w >> 31) & 1, opc = (w >> 29) & 3, hw = (w >> 21) & 3;
    final imm16 = (w >> 5) & 0xFFFF, rd = w & 0x1F;
    final m = opc == 0 ? 'movn' : (opc == 2 ? 'movz' : (opc == 3 ? 'movk' : '.word'));
    final sh = hw * 16;
    return '$m ${_r(rd, sf)}, #${_h(imm16, 16)}${sh > 0 ? ', lsl #$sh' : ''}';
  }
  if ((w & 0x1F000000) == 0x11000000) { // ADD/SUB imm
    final sf = (w >> 31) & 1, op = (w >> 30) & 1, s = (w >> 29) & 1;
    final sh = (w >> 22) & 1, imm12 = (w >> 10) & 0xFFF, rn = (w >> 5) & 0x1F, rd = w & 0x1F;
    final immTxt = '#$imm12${sh == 1 ? ', lsl #12' : ''}';
    final rnTxt = _rsp(rn, sf);
    // S=1 且 Rd=31 表示结果丢弃，按惯例折叠成 cmp / cmn（Rd 在 S=1 时是 ZR，不是 SP）
    if (s == 1 && rd == 31) return '${op == 1 ? 'cmp' : 'cmn'} $rnTxt, $immTxt';
    final mn = s == 1 ? (op == 1 ? 'subs' : 'adds') : (op == 1 ? 'sub' : 'add');
    return '$mn ${_rsp(rd, sf)}, $rnTxt, $immTxt';
  }
  if ((w & 0x1F200000) == 0x0B000000) { // ADD/SUB shifted reg
    final sf = (w >> 31) & 1, op = (w >> 30) & 1, s = (w >> 29) & 1;
    final rm = (w >> 16) & 0x1F, imm6 = (w >> 10) & 0x3F, rn = (w >> 5) & 0x1F, rd = w & 0x1F;
    if (sf == 0 && imm6 >= 32) return '.word ${_h(w, 32)}';
    // 移位寄存器形式里 31 号是 ZR，SP 只能用扩展寄存器形式
    final mn = s == 1 ? (op == 1 ? 'subs' : 'adds') : (op == 1 ? 'sub' : 'add');
    final sh = imm6 > 0 ? ', ${_sh((w >> 22) & 3)} #$imm6' : '';
    return '$mn ${_rz(rd, sf)}, ${_rz(rn, sf)}, ${_rz(rm, sf)}$sh';
  }
  if ((w & 0x1F000000) == 0x0A000000) { // logical shifted reg
    final sf = (w >> 31) & 1, opc = (w >> 29) & 3, n = (w >> 21) & 1, rm = (w >> 16) & 0x1F;
    final imm6 = (w >> 10) & 0x3F, rn = (w >> 5) & 0x1F, rd = w & 0x1F;
    if (sf == 0 && imm6 >= 32) return '.word ${_h(w, 32)}';
    // opc:N 组合：and/bic orr/orn eor/eon ands/bics
    final mn = ['and', 'bic', 'orr', 'orn', 'eor', 'eon', 'ands', 'bics'][(opc << 1) | n];
    final sh = imm6 > 0 ? ', ${_sh((w >> 22) & 3)} #$imm6' : '';
    if (opc == 1 && rn == 31 && n == 0) return 'mov ${_r(rd, sf)}, ${_r(rm, sf)}$sh';
    if (opc == 1 && rn == 31 && n == 1) return 'mvn ${_r(rd, sf)}, ${_r(rm, sf)}$sh';
    return '$mn ${_r(rd, sf)}, ${_r(rn, sf)}, ${_r(rm, sf)}$sh';
  }
  if ((w & 0x1F000000) == 0x1B000000) { // MADD/MSUB/MUL 与 SMULH/UMULH
    final sf = (w >> 31) & 1, rm = (w >> 16) & 0x1F, ra = (w >> 10) & 0x1F, rn = (w >> 5) & 0x1F, rd = w & 0x1F;
    final op = (w >> 15) & 1;
    final op31 = (w >> 21) & 7;
    if (op31 == 2 && op == 0 && ra == 31) return 'smulh ${_r(rd, sf)}, ${_r(rn, sf)}, ${_r(rm, sf)}';
    if (op31 == 6 && op == 0 && ra == 31) return 'umulh ${_r(rd, sf)}, ${_r(rn, sf)}, ${_r(rm, sf)}';
    if (op31 != 0) return '.word ${_h(w, 32)}'; // 长乘/高位乘的其余组合不在本版覆盖
    if (op == 1) return 'msub ${_r(rd, sf)}, ${_r(rn, sf)}, ${_r(rm, sf)}, ${_r(ra, sf)}';
    if (ra == 31) return 'mul ${_r(rd, sf)}, ${_r(rn, sf)}, ${_r(rm, sf)}';
    return 'madd ${_r(rd, sf)}, ${_r(rn, sf)}, ${_r(rm, sf)}, ${_r(ra, sf)}';
  }
  // Load/Store unsigned immediate —— size 决定访问宽度，opc 决定存储/加载/符号扩展
  if ((w & 0x3B000000) == 0x39000000) {
    final size = (w >> 30) & 3, opc = (w >> 22) & 3;
    final imm12 = (w >> 10) & 0xFFF, rn = (w >> 5) & 0x1F, rt = w & 0x1F;
    final off = imm12 << size;
    final base = '[${_rsp(rn, 1)}${off > 0 ? ', #$off' : ''}]'; // 基址 31 号是 sp
    if (size == 3) {
      // 双字：opc=0 str xt / opc=1 ldr xt / opc=2 prfm / opc=3 未分配
      if (opc == 0) return 'str ${_rz(rt, 1)}, $base';
      if (opc == 1) return 'ldr ${_rz(rt, 1)}, $base';
      if (opc == 2) return 'prfm $base';
      return '.word ${_h(w, 32)}';
    }
    // size=0/1/2：opc=0 存储(w)，opc=1 加载(w)，opc=2 有符号加载到 x，
    // opc=3 在 size=0/1 是「有符号加载到 w」，size=2 是 prfm
    const mnSt = ['strb', 'strh', 'str'];
    const mnLd = ['ldrb', 'ldrh', 'ldr'];
    const mnSx = ['ldrsb', 'ldrsh', 'ldrsw'];
    if (opc == 0) return '${mnSt[size]} ${_rz(rt, 0)}, $base';
    if (opc == 1) return '${mnLd[size]} ${_rz(rt, 0)}, $base';
    if (opc == 2) return '${mnSx[size]} ${_rz(rt, 1)}, $base';
    if (size == 2) return 'prfm $base';
    return '${mnSx[size]} ${_rz(rt, 0)}, $base';
  }
  // LDP/STP
  if ((w & 0x3A000000) == 0x28000000) {
    final opc = (w >> 30) & 3, v = (w >> 26) & 1, mode = (w >> 23) & 3, l = (w >> 22) & 1;
    int imm7 = (w >> 15) & 0x7F;
    if ((imm7 & 0x40) != 0) imm7 -= 0x80;
    final rt2 = (w >> 10) & 0x1F, rn = (w >> 5) & 0x1F, rt = w & 0x1F;
    if (v == 1) return '.word ${_h(w, 32)}';
    // opc: 0→32 位 w，2→64 位 x，1(L=1)→ldpsw x，1(L=0)/3→非法
    if (opc == 3 || (opc == 1 && l == 0)) return '.word ${_h(w, 32)}';
    final scale = opc == 2 ? 3 : 2;
    final off = imm7 << scale;
    final reg = opc == 0 ? 'w' : 'x';
    final mn = opc == 1 ? 'ldpsw' : (l == 1 ? 'ldp' : 'stp');
    String a;
    final rnb = _rsp(rn, 1); // 基址可能是 sp（x31）
    if (mode == 1) { a = '[$rnb], #$off'; }        // post-index
    else if (mode == 3) { a = '[$rnb, #$off]!'; }  // pre-index
    else { a = '[$rnb${off != 0 ? ', #$off' : ''}]'; }
    return '$mn $reg$rt, $reg$rt2, $a';
  }
  return '.word ${_h(w, 32)}';
}

// ---------- 控制流图（O(n) 线性切块） ----------
List<CfgNode> buildCfg(List<AsmInsn> ins) {
  if (ins.isEmpty) return const [];
  final indexOfAddr = <int, int>{};
  for (int i = 0; i < ins.length; i++) { indexOfAddr[ins[i].addr] = i; }
  final leaders = <int>{0};

  bool isCtrl(String t) =>
      t == 'ret' || t.startsWith('ret ') || t.startsWith('b ') || t.startsWith('bl ') ||
      t.startsWith('br ') || RegExp(r'^b\.[a-z]+ ').hasMatch(t) || t.startsWith('cbz ') || t.startsWith('cbnz ');

  for (int i = 0; i < ins.length; i++) {
    final t = ins[i].text;
    if (isCtrl(t)) {
      if (i + 1 < ins.length) leaders.add(i + 1);
      final m = RegExp(r'0x[0-9a-f]+').firstMatch(t);
      if (m != null) {
        final tgt = int.parse(m.group(0)!.substring(2), radix: 16);
        final idx = indexOfAddr[tgt];
        if (idx != null) leaders.add(idx);
      }
    }
  }

  final starts = leaders.toList()..sort();
  final cfg = <CfgNode>[];
  for (int s = 0; s < starts.length; s++) {
    final si = starts[s];
    final ei = (s + 1 < starts.length) ? starts[s + 1] : ins.length;
    if (si >= ei) continue;
    final last = ins[ei - 1];
    final lt = last.text;
    final succ = <int>{};
    final isUncondB = lt.startsWith('b ');
    final isCond = RegExp(r'^b\.[a-z]+ ').hasMatch(lt) || lt.startsWith('cbz ') || lt.startsWith('cbnz ');
    final isBr = lt.startsWith('br ');
    final isRet = lt == 'ret' || lt.startsWith('ret ');
    if (isUncondB || isCond || isBr) {
      final m = RegExp(r'0x[0-9a-f]+').firstMatch(lt);
      if (m != null) { final tgt = int.parse(m.group(0)!.substring(2), radix: 16); if (indexOfAddr.containsKey(tgt)) succ.add(tgt); }
    }
    // 顺序落入下块：除无条件跳转/间接跳转/返回外都有；调用 bl 有（返回后继续）
    final fallThrough = !(isUncondB || isBr || isRet);
    if (fallThrough && ei < ins.length) succ.add(ins[ei].addr);
    cfg.add(CfgNode(ins[si].addr, succ.toList()));
  }
  return cfg;
}
