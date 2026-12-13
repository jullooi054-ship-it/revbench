import 'dart:typed_data';

import '../models.dart';

class ElfSection {
  final String name;
  final int type;
  final int flags;
  final int addr;
  final int offset;
  final int size;
  final Uint8List bytes;
  ElfSection(this.name, this.type, this.flags, this.addr, this.offset, this.size, this.bytes);
}

class ElfInfo {
  final String machine;
  final List<ElfSection> sections;

  /// 已定义的函数符号（STT_FUNC 且 st_value 落在 .text 内），按地址升序。
  /// 供「函数列表点一下跳反汇编」用；没有符号表时为空。
  final List<FunctionSym> funcs;

  ElfInfo(this.machine, this.sections, this.funcs);

  ElfSection? section(String n) {
    for (final s in sections) {
      if (s.name == n) return s;
    }
    return null;
  }
}

const int _shtSymtab = 2;
const int _shtDynsym = 11;

String _cstr(Uint8List b, int off) {
  final sb = StringBuffer();
  int i = off;
  while (i >= 0 && i < b.length && b[i] != 0 && sb.length < 256) {
    sb.writeCharCode(b[i]);
    i++;
  }
  return sb.toString();
}

String _machineName(int m) {
  switch (m) {
    case 183:
      return 'arm64';
    case 40:
      return 'arm';
    case 3:
      return 'x86';
    case 62:
      return 'x86_64';
    case 8:
      return 'mips';
    default:
      return 'machine#$m';
  }
}

ElfInfo? parseElf(Uint8List b) {
  if (b.length < 0x40) return null;
  if (!(b[0] == 0x7F && b[1] == 0x45 && b[2] == 0x4C && b[3] == 0x46)) return null;
  final is64 = b[4] == 2;
  final bd = ByteData.sublistView(b);
  int u2(int o) => bd.getUint16(o, Endian.little);
  int u4(int o) => bd.getUint32(o, Endian.little);
  int u8(int o) => bd.getUint64(o, Endian.little);
  bool inRange(int o, int need) => o >= 0 && need >= 0 && o + need <= b.length;
  final machine = _machineName(u2(0x12));

  late int shoff, shentsize, shnum, shstrndx;
  if (is64) {
    shoff = u8(0x28).toInt();
    shentsize = u2(0x3A);
    shnum = u2(0x3C);
    shstrndx = u2(0x3E);
  } else {
    shoff = u4(0x20);
    shentsize = u2(0x2E);
    shnum = u2(0x30);
    shstrndx = u2(0x32);
  }
  if (shoff <= 0 || shnum <= 0 || shentsize <= 0) {
    return ElfInfo(machine, const [], const []);
  }
  // 段头表本身要落在文件内，且条目尺寸不能小于结构体尺寸
  final minEnt = is64 ? 64 : 40;
  if (shentsize < minEnt || !inRange(shoff, shentsize * shnum)) {
    return ElfInfo(machine, const [], const []);
  }

  // rows: [nameOff, type, flags, addr, offset, size, link]
  final rows = <List<int>>[];
  for (int i = 0; i < shnum; i++) {
    final o = shoff + i * shentsize;
    if (!inRange(o, minEnt)) break;
    if (is64) {
      rows.add([
        u4(o),
        u4(o + 4),
        u8(o + 8).toInt(),
        u8(o + 16).toInt(),
        u8(o + 24).toInt(),
        u8(o + 32).toInt(),
        u4(o + 40),
      ]);
    } else {
      rows.add([
        u4(o),
        u4(o + 4),
        u4(o + 8),
        u4(o + 12),
        u4(o + 16),
        u4(o + 20),
        u4(o + 24),
      ]);
    }
  }

  Uint8List strtab = Uint8List(0);
  if (shstrndx >= 0 && shstrndx < rows.length) {
    final st = rows[shstrndx];
    final s0 = st[4];
    final s1 = (st[4] + st[5]).clamp(0, b.length);
    if (s0 >= 0 && s0 <= s1 && s1 <= b.length) {
      strtab = Uint8List.sublistView(b, s0, s1);
    }
  }

  final sections = <ElfSection>[];
  for (final r in rows) {
    final name = (r[0] >= 0 && r[0] < strtab.length) ? _cstr(strtab, r[0]) : '';
    final type = r[1], flags = r[2], addr = r[3], off = r[4], sz = r[5];
    Uint8List secBytes = Uint8List(0);
    if (type != 8 && off >= 0 && off < b.length) {
      // 8 = SHT_NOBITS（.bss 不占文件）
      final end = (off + sz).clamp(0, b.length);
      if (end > off) secBytes = Uint8List.sublistView(b, off, end);
    }
    sections.add(ElfSection(name, type, flags, addr, off, sz, secBytes));
  }

  final funcs = _parseFuncs(b, rows, sections, is64, inRange);
  return ElfInfo(machine, sections, funcs);
}

/// 解析 .symtab / .dynsym，只留落在 .text 内的 STT_FUNC，地址即 vmaddr。
List<FunctionSym> _parseFuncs(
  Uint8List b,
  List<List<int>> rows,
  List<ElfSection> sections,
  bool is64,
  bool Function(int, int) inRange,
) {
  // 1) .text 的地址区间，作为「这个符号是否可跳转」的判据
  int textAddr = -1;
  int textEnd = -1;
  for (final s in sections) {
    if (s.name == '.text' && s.size > 0) {
      textAddr = s.addr;
      textEnd = s.addr + s.size;
      break;
    }
  }
  if (textAddr < 0 || textEnd <= textAddr) return const [];

  final entSize = is64 ? 24 : 16;
  final seen = <String>{};
  final out = <FunctionSym>[];
  for (int i = 0; i < rows.length && out.length < 20000; i++) {
    final r = rows[i];
    if (r[1] != _shtSymtab && r[1] != _shtDynsym) continue;
    final symOff = r[4], symSize = r[5], link = r[6];
    if (symOff <= 0 || symSize < entSize || !inRange(symOff, symSize)) continue;
    // 字符串表由 sh_link 指向，不假设它叫 .strtab
    if (link <= 0 || link >= rows.length) continue;
    final strOff = rows[link][4], strSize = rows[link][5];
    if (strOff < 0 || strSize <= 0 || !inRange(strOff, strSize)) continue;
    final strEnd = strOff + strSize;

    final count = symSize ~/ entSize;
    for (int k = 0; k < count && out.length < 20000; k++) {
      final o = symOff + k * entSize;
      if (!inRange(o, entSize)) break;
      int stName, stValue, stShndx;
      int stInfo;
      if (is64) {
        stName = b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
        stInfo = b[o + 4];
        stShndx = b[o + 6] | (b[o + 7] << 8);
        stValue = _u8le(b, o + 8);
      } else {
        stName = b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
        stValue = b[o + 4] | (b[o + 5] << 8) | (b[o + 6] << 16) | (b[o + 7] << 24);
        stInfo = b[o + 12];
        stShndx = b[o + 14] | (b[o + 15] << 8);
      }
      if ((stInfo & 0xF) != 2) continue; // STT_FUNC
      if (stShndx == 0) continue; // SHN_UNDEF：外部引用，无本地地址
      if (stValue <= 0 || stValue < textAddr || stValue >= textEnd) continue;
      final nameOff = strOff + stName;
      if (stName <= 0 || nameOff < strOff || nameOff >= strEnd) continue;
      final nm = _cstrBounded(b, nameOff, strEnd);
      if (nm.isEmpty || nm.length > 256) continue;
      if (!seen.add('$nm@$stValue')) continue;
      out.add(FunctionSym(nm, stValue));
    }
  }
  out.sort((a, b) => a.addr.compareTo(b.addr));
  return out;
}

int _u8le(Uint8List b, int o) =>
    b[o] + (b[o + 1] << 8) + (b[o + 2] << 16) + (b[o + 3] << 24) +
    (b[o + 4] << 32) + (b[o + 5] << 40) + (b[o + 6] << 48) + (b[o + 7] << 56);

String _cstrBounded(Uint8List b, int start, int end) {
  final sb = StringBuffer();
  int i = start;
  while (i < end && i < b.length && b[i] != 0 && sb.length < 256) {
    sb.writeCharCode(b[i]);
    i++;
  }
  return sb.toString();
}
