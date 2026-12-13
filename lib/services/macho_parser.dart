import 'dart:typed_data';
import '../models.dart';

class MachoInfo {
  final String arch;
  final CodeBlob? text;
  final List<String> dylibs;
  final List<String> strings;
  final List<FunctionSym> symbols;
  MachoInfo(this.arch, this.text, this.dylibs, this.strings, this.symbols);
}

const int _cpuTypeArm64 = 0x0100000C;
const int _cpuTypeX86_64 = 0x01000007;
const int _cpuTypeArm64_32 = 0x0200000C;

/// 是不是 Mach-O（含 FAT 通用二进制）。判据是文件头魔数 + 结构合理性，
/// 与扩展名无关：IPA 里的主二进制 `Payload/X.app/X` 和框架二进制都没有扩展名。
bool isMachOMagic(Uint8List b) {
  if (b.length < 32) return false;
  final bd = ByteData.sublistView(b);
  final le = bd.getUint32(0, Endian.little);
  final be = bd.getUint32(0, Endian.big);
  if (le == 0xFEEDFACF) {
    // 64 位小端 Mach-O：ncmds/sizeofcmds 必须自洽，避免把随机字节当 Mach-O
    final ncmds = bd.getUint32(16, Endian.little);
    final sizeofcmds = bd.getUint32(20, Endian.little);
    return ncmds > 0 && ncmds < 10000 && sizeofcmds >= 8 && 32 + sizeofcmds <= b.length;
  }
  if (be == 0xCAFEBABE) return _looksFat(b, bd, false);
  if (be == 0xCAFEBABF) return _looksFat(b, bd, true);
  return false;
}

/// 32 位 Mach-O（0xFEEDFACE 小端 / 0xCEFAEDFE 大端），只用来给用户明确报错。
bool isMachO32(Uint8List b) {
  if (b.length < 28) return false;
  final bd = ByteData.sublistView(b);
  final le = bd.getUint32(0, Endian.little);
  if (le != 0xFEEDFACE) return false;
  final ncmds = bd.getUint32(16, Endian.little);
  return ncmds > 0 && ncmds < 10000;
}

/// FAT 头合理性校验。Java `.class` 也是大端 0xCAFEBABE，但紧随其后的
/// 是 minor/major 版本号，凑不出「架构数合理 + 每个架构 cputype 合法 +
/// 每个 slice 偏移/大小都落在文件内」这三件事同时成立。
bool _looksFat(Uint8List b, ByteData bd, bool fat64) {
  final n = bd.getUint32(4, Endian.big);
  if (n <= 0 || n > 32) return false;
  final entSize = fat64 ? 32 : 20;
  final headEnd = 8 + n * entSize;
  if (headEnd > b.length) return false;
  for (int i = 0; i < n; i++) {
    final p = 8 + i * entSize;
    final cputype = bd.getUint32(p, Endian.big);
    if (!_knownCpu(cputype)) return false;
    final off = fat64 ? _u8be(b, p + 8) : bd.getUint32(p + 8, Endian.big);
    final sz = fat64 ? _u8be(b, p + 16) : bd.getUint32(p + 12, Endian.big);
    if (off < headEnd || sz <= 0 || off + sz > b.length) return false;
    if (off + 32 > b.length) return false;
    // slice 里必须是 Mach-O 头，否则不是真的 FAT 包
    if (bd.getUint32(off, Endian.little) != 0xFEEDFACF) return false;
  }
  return true;
}

bool _knownCpu(int c) =>
    c == 7 || c == 0x01000007 || c == 12 || c == _cpuTypeArm64 || c == _cpuTypeArm64_32 || c == 18;

int _u8be(Uint8List b, int o) =>
    (b[o] << 56) + (b[o + 1] << 48) + (b[o + 2] << 40) + (b[o + 3] << 32) +
    (b[o + 4] << 24) + (b[o + 5] << 16) + (b[o + 6] << 8) + b[o + 7];

// 解析 Mach-O（64 位小端，含 FAT 通用二进制，自动挑 arm64 slice）
MachoInfo? parseMacho(Uint8List b) {
  if (b.length < 32) return null;
  final bd = ByteData.sublistView(b);
  int u4be(int o) => bd.getUint32(o, Endian.big);
  int u4le(int o) => bd.getUint32(o, Endian.little);
  int u8le(int o) => bd.getUint64(o, Endian.little);

  // FAT 里每个 slice 内部的 offset 都是「相对 slice 起点」的，
  // 所以拿到 base 后，所有文件偏移统一 base + sliceRelativeOffset。
  int base = 0;
  int sliceEnd = b.length;
  final magicBe = u4be(0);
  if (magicBe == 0xCAFEBABE || magicBe == 0xCAFEBABF) {
    final fat64 = magicBe == 0xCAFEBABF;
    final n = u4be(4);
    if (n <= 0 || n > 32) return null;
    final entSize = fat64 ? 32 : 20;
    if (8 + n * entSize > b.length) return null;
    int chosen = -1;
    int chosenSize = 0;
    for (int i = 0; i < n; i++) {
      final p = 8 + i * entSize;
      final cputype = u4be(p);
      final off = fat64 ? _u8be(b, p + 8) : u4be(p + 8);
      final sz = fat64 ? _u8be(b, p + 16) : u4be(p + 12);
      if (off < 0 || sz <= 0 || off + sz > b.length) continue;
      if (cputype == _cpuTypeArm64) {
        chosen = off;
        chosenSize = sz;
        break;
      }
      if (chosen < 0) {
        chosen = off;
        chosenSize = sz;
      }
    }
    if (chosen < 0) return null;
    base = chosen;
    sliceEnd = chosen + chosenSize;
  }
  if (base < 0 || base + 32 > b.length || base + 32 > sliceEnd) return null;
  if (u4le(base) != 0xFEEDFACF) return null; // 仅 64 位小端

  final cpuType = u4le(base + 4);
  final ncmds = u4le(base + 16);
  if (ncmds <= 0 || ncmds > 10000) return null;
  String arch;
  switch (cpuType) {
    case _cpuTypeArm64:
      arch = 'arm64';
      break;
    case _cpuTypeX86_64:
      arch = 'x86_64';
      break;
    default:
      arch = 'cpu#0x${cpuType.toRadixString(16)}';
  }

  // 切片内取字节：off 为 slice 相对偏移
  Uint8List sliceBytes(int off, int sz) {
    final abs = base + off;
    final end = (abs + sz).clamp(0, sliceEnd);
    if (abs < base || abs >= end) return Uint8List(0);
    return Uint8List.sublistView(b, abs, end);
  }

  int p = base + 32;
  final dylibs = <String>[];
  CodeBlob? text;
  int symoff = 0, nsyms = 0, stroff = 0, strsize = 0;
  // nlist 的 n_sect 是「跨所有段连续编号」的 1-based 序号，
  // 记下 __text 的序号，符号列表就只收真代码段里的函数，不掺数据符号。
  int sectCursor = 0;
  int textSectNo = 0;

  for (int i = 0; i < ncmds && p + 8 <= sliceEnd; i++) {
    final cmd = u4le(p), size = u4le(p + 4);
    if (size < 8 || p + size > sliceEnd) break;
    if (cmd == 0x19) {
      // LC_SEGMENT_64：段头 72 字节，其后每节 80 字节
      final nsects = u4le(p + 64);
      int s = p + 72;
      for (int k = 0; k < nsects && s + 80 <= p + size; k++) {
        sectCursor++;
        final sectName = _name(b, s, 16);
        final segn = _name(b, s + 16, 16);
        if (sectName == '__text' && segn == '__TEXT' && text == null) {
          text = CodeBlob(u8le(s + 32).toInt(), sliceBytes(u4le(s + 48), u8le(s + 40).toInt()));
          textSectNo = sectCursor;
        }
        s += 80;
      }
    } else if (cmd == 0xC ||
        cmd == 0x18 ||
        cmd == 0x1F ||
        cmd == 0x20 ||
        cmd == 0x23 ||
        cmd == 0x80000018 ||
        cmd == 0x8000001F ||
        cmd == 0x80000023) {
      // LC_LOAD_DYLIB(0xC) / LC_LOAD_WEAK_DYLIB(0x18) / LC_REEXPORT_DYLIB(0x1F)
      // / LC_LAZY_LOAD_DYLIB(0x20) / LC_LOAD_UPWARD_DYLIB(0x23)
      // 后四个带 LC_REQ_DYLD(0x80000000)，两种写法都收；name 偏移相对 load command 起点
      final nameOff = u4le(p + 8);
      if (nameOff > 8 && nameOff < size) dylibs.add(_name(b, p + nameOff, 256));
    } else if (cmd == 0x2) {
      // LC_SYMTAB
      symoff = u4le(p + 8);
      nsyms = u4le(p + 12);
      stroff = u4le(p + 16);
      strsize = u4le(p + 20);
    }
    p += size;
  }

  // __cstring 抽字符串（同样按 slice 相对偏移 + base 读）
  final strings = <String>[];
  {
    int q = base + 32;
    for (int i = 0; i < ncmds && q + 8 <= sliceEnd; i++) {
      final cmd = u4le(q), size = u4le(q + 4);
      if (size < 8 || q + size > sliceEnd) break;
      if (cmd == 0x19) {
        final nsects = u4le(q + 64);
        int s = q + 72;
        for (int k = 0; k < nsects && s + 80 <= q + size; k++) {
          final sectName = _name(b, s, 16);
          if (sectName == '__cstring') {
            final off = base + u4le(s + 48);
            final sz = u8le(s + 40).toInt();
            final end = (off + sz).clamp(0, sliceEnd);
            int idx = off;
            while (idx < end && strings.length < 5000) {
              final st = idx;
              while (idx < end && b[idx] != 0 && idx - st < 256) {
                idx++;
              }
              if (idx > st) {
                final sb = StringBuffer();
                for (int j = st; j < idx; j++) {
                  final ch = b[j];
                  if (ch >= 32 && ch < 127) sb.writeCharCode(ch);
                }
                if (sb.length >= 3) strings.add(sb.toString());
              }
              idx++;
            }
          }
          s += 80;
        }
      }
      q += size;
    }
  }

  // LC_SYMTAB 抽函数符号。nlist_64 每项 16 字节：
  // n_strx(0,4) n_type(4,1) n_sect(5,1) n_desc(6,2) n_value(8,8)
  // 只要 N_SECT（0x0E，已定义在本段、带真实 vmaddr 的函数）；
  // N_UNDF（外部未定义引用，n_value=0）和 N_STAB 全部跳过。
  final symbols = <FunctionSym>[];
  if (symoff > 0 && stroff > 0 && nsyms > 0 && strsize > 0) {
    final symBase = base + symoff;
    final strBase = base + stroff;
    final strEnd = strBase + strsize;
    final symEnd = symBase + nsyms * 16;
    if (symBase > base && symEnd <= sliceEnd && strBase > base && strEnd <= sliceEnd) {
      for (int i = 0; i < nsyms && symbols.length < 20000; i++) {
        final e = symBase + i * 16;
        if (e + 16 > symEnd) break;
        final nStrx = u4le(e);
        final nType = b[e + 4];
        final nValue = u8le(e + 8).toInt();
        if ((nType & 0xE0) != 0) continue; // N_STAB 调试符号
        if ((nType & 0x0E) != 0x0E) continue; // 只要 N_SECT
        final nSect = b[e + 5];
        if (textSectNo > 0 && nSect != textSectNo) continue; // 只要 __text 里的，别把数据符号混进来
        if (nValue <= 0) continue;
        final nameOff = strBase + nStrx;
        if (nStrx <= 0 || nameOff < strBase || nameOff >= strEnd) continue;
        final nm = _cstrBounded(b, nameOff, strEnd);
        if (nm.isEmpty || nm.length > 256) continue;
        symbols.add(FunctionSym(nm, nValue));
      }
    }
  }
  symbols.sort((a, b) => a.addr.compareTo(b.addr));

  return MachoInfo(arch, text, dylibs, strings, symbols);
}

String _name(Uint8List b, int off, int len) {
  final sb = StringBuffer();
  if (off < 0) return '';
  for (int i = 0; i < len && off + i < b.length && b[off + i] != 0; i++) {
    sb.writeCharCode(b[off + i]);
  }
  return sb.toString();
}

String _cstrBounded(Uint8List b, int start, int end) {
  final sb = StringBuffer();
  int i = start;
  while (i < end && i < b.length && b[i] != 0 && sb.length < 256) {
    sb.writeCharCode(b[i]);
    i++;
  }
  return sb.toString();
}
