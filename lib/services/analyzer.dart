import 'dart:io';
import 'dart:typed_data';
import '../models.dart';
import 'dex_parser.dart';
import 'elf_parser.dart';
import 'macho_parser.dart';
import 'aarch64.dart';
import 'zip_reader.dart';

const int kMaxFileBytes = 300 * 1024 * 1024; // 300MB 原始文件上限

/// 总解压预算。400MB 是权衡值：既要拦住 zip 炸弹（几 KB 解开成 GB 级），
/// 又要让「四五个几十 MB 的 .so」这类合法大包能完整分析。
/// 注意这只是累计解压字节计数器，不驻留内存（单条目解完就丢，只有 primary 保留）。
const int kMaxUncompressed = 400 * 1024 * 1024;

/// 单条目解压上限。超过只跳过该条目，不把整包判成炸弹。
const int kMaxEntryBytes = 128 * 1024 * 1024;

/// compute() 入口：在后台 isolate 里分析一个安装包。
///
/// 传路径而不是字节：zip 走随机读 + 流式解压，不必先把几百 MB 全读进内存；
/// 只有 Mach-O 这种必须整份解析的格式才整读。
AnalysisResult analyzeEntry(String path) {
  final f = File(path);
  final len = f.lengthSync();
  if (len < 4) throw '文件太小，不是有效安装包';
  if (len > kMaxFileBytes) {
    throw '文件 ${(len / 1048576).toStringAsFixed(0)}MB 超过 300MB 上限，拒绝解析（防内存爆炸）';
  }
  final name = path.split(Platform.pathSeparator).last;

  // 先只读文件头 4 字节决定分派，避免对大包做无谓的全量读入
  final head = _readHead(f, 4);
  if (_isMachOHead(head)) {
    final bytes = _readAll(f, len);
    if (!isMachOMagic(bytes)) {
      throw '文件头像 Mach-O，但结构不合法（可能已损坏或被截断）';
    }
    return _analyzeMacho(bytes, name);
  }
  if (_isMachO32Head(head)) throw '这是 32 位 Mach-O，本版仅支持 64 位（arm64）';

  final zr = ZipReader.openFile(path);
  try {
    return _analyzeZip(zr, name, len);
  } finally {
    zr.close();
  }
}

/// 内存版入口（单测与小程序包用）。解压上限与文件版完全一致。
AnalysisResult analyzeBytes(Uint8List bytes, String fileName) {
  if (bytes.length < 4) throw '文件太小，不是有效安装包';
  if (isMachOMagic(bytes)) return _analyzeMacho(bytes, fileName);
  if (isMachO32(bytes)) throw '这是 32 位 Mach-O，本版仅支持 64 位（arm64）';
  final zr = ZipReader.openBytes(bytes);
  try {
    return _analyzeZip(zr, fileName, bytes.length);
  } finally {
    zr.close();
  }
}

Uint8List _readHead(File f, int n) {
  final raf = f.openSync();
  try {
    final want = f.lengthSync() < n ? f.lengthSync() : n;
    return raf.readSync(want);
  } finally {
    raf.closeSync();
  }
}

/// 分块读入，避免 `readAsBytesSync` 之外再复制一份（一次分配、就地填充）。
Uint8List _readAll(File f, int len) {
  final out = Uint8List(len);
  final raf = f.openSync();
  try {
    int got = 0;
    while (got < len) {
      final r = raf.readIntoSync(out, got, len);
      if (r <= 0) break;
      got += r;
    }
    if (got < len) return Uint8List.sublistView(out, 0, got);
    return out;
  } finally {
    raf.closeSync();
  }
}

bool _isMachOHead(Uint8List b) {
  if (b.length < 4) return false;
  final bd = ByteData.sublistView(b);
  if (bd.getUint32(0, Endian.little) == 0xFEEDFACF) return true;
  final be = bd.getUint32(0, Endian.big);
  return be == 0xCAFEBABE || be == 0xCAFEBABF;
}

bool _isMachO32Head(Uint8List b) {
  if (b.length < 4) return false;
  return ByteData.sublistView(b).getUint32(0, Endian.little) == 0xFEEDFACE;
}

AnalysisResult _analyzeMacho(Uint8List bytes, String fileName) {
  final mi = parseMacho(bytes);
  if (mi == null) {
    throw 'Mach-O 解析失败：结构不合法或不是 64 位小端格式';
  }
  List<AsmInsn> dis = [];
  if (mi.text != null && mi.arch == 'arm64') {
    dis = disasmAArch64(mi.text!.bytes, mi.text!.addr, max: 20000);
  }
  final a = Analysis(
    title: fileName,
    arch: mi.arch,
    size: bytes.length,
    modules: mi.dylibs.isEmpty ? <String>['(无 dylib)'] : mi.dylibs,
    strings: mi.strings,
    functions: mi.symbols,
    text: mi.text,
    rawPrimary: bytes,
    primaryName: fileName,
  );
  return AnalysisResult(a, dis, buildCfg(dis));
}

AnalysisResult _analyzeZip(ZipReader zr, String fileName, int fileSize) {
  final budget = UnzipBudget(kMaxUncompressed);
  final notes = <String>[]; // 跳过/降级的痕迹，最后随 Analysis 一起交给界面
  final entries = zr.entries;

  final modules = <String>[];
  Uint8List? manifest;
  for (final e in entries) {
    if (e.isDir) continue;
    final n = e.name;
    if (n.endsWith('.so') || n.endsWith('.dylib') || n.endsWith('.dex')) modules.add(n);
    if (n == 'AndroidManifest.xml' && e.supported && manifest == null) {
      manifest = _tryExtract(zr, e, budget, maxOut: 4 * 1024 * 1024, notes: notes);
    }
  }

  String arch = '';
  CodeBlob? text;
  var strings = <String>[];
  var functions = <FunctionSym>[];
  Uint8List? primary;
  String primaryName = '';

  // ---- Android：优先 arm64 的 .so，拿 .text 与真实函数符号 ----
  // 先按路径把 arm64-v8a 排前面：APK 里常同时塞 x86_64/armeabi 的大 so，
  // 若先解压那些，200MB 解压预算会被吃光，真正的 arm64 模块反而解不出来。
  final soCands = entries
      .where((e) => !e.isDir && e.supported && e.name.endsWith('.so'))
      .toList()
    ..sort((a, b) {
      final ra = a.name.contains('arm64') ? 0 : 1;
      final rb = b.name.contains('arm64') ? 0 : 1;
      return ra.compareTo(rb);
    });
  int triedSo = 0;
  int triedNonArm = 0;
  for (final e in soCands) {
    if (text != null || triedSo >= 4) break;
    // 路径里没有 arm64 的（x86_64 / armeabi 等）最多试 1 个：
    // 它们不可能是要反汇编的目标，全解一遍只会把解压预算吃光。
    if (!e.name.contains('arm64')) {
      if (triedNonArm >= 1) continue;
      triedNonArm++;
    }
    triedSo++;
    final b = _tryExtract(zr, e, budget, notes: notes);
    if (b == null) continue;
    final elf = parseElf(b);
    if (elf == null) continue;
    if (elf.machine != 'arm64') continue; // 一期只解 arm64
    final t = elf.section('.text');
    if (t == null || t.bytes.isEmpty) continue;
    arch = 'arm64';
    text = CodeBlob(t.addr, t.bytes);
    functions = elf.funcs;
    primary = b;
    primaryName = e.name;
  }

  // ---- dex：字符串 + Java 方法（无地址，只能搜不能跳） ----
  // 与 native 符号合并：Android 上 Java 方法与 native 函数都要能在函数页里搜到，
  // 不能因为先拿到了 ELF 符号就把 dex 方法整段丢掉。
  var dexStrings = <String>[];
  var dexFuncs = <FunctionSym>[];
  for (final e in entries) {
    if (e.isDir || !e.supported || !e.name.endsWith('.dex')) continue;
    final b = _tryExtract(zr, e, budget, maxOut: kMaxEntryBytes, notes: notes); // 与 .so 同级，别单独特判 dex
    if (b == null) continue;
    final info = parseDex(b);
    if (info.strings.isEmpty && info.methods.isEmpty) continue;
    dexStrings = info.strings;
    dexFuncs = info.methods.map((m) => FunctionSym(m.sig, -1)).toList();
    if (primary == null) {
      primary = b;
      primaryName = e.name;
    }
    break;
  }
  if (strings.isEmpty) strings = dexStrings;
  if (functions.isEmpty) {
    functions = dexFuncs;
  } else if (dexFuncs.isNotEmpty) {
    final merged = <FunctionSym>[...functions];
    for (final f in dexFuncs) {
      if (merged.length >= 10000) break;
      merged.add(f);
    }
    functions = merged;
  }

  // ---- iOS：IPA 里的主二进制与框架二进制都没有扩展名，只能按结构认 ----
  if (text == null) {
    final cands = entries
        .where((e) => !e.isDir && e.supported && _ipaBinRank(e.name) < 9)
        .toList()
      ..sort((a, b) => _ipaBinRank(a.name).compareTo(_ipaBinRank(b.name)));
    int tried = 0;
    for (final e in cands) {
      if (text != null || tried >= 16) break; // 上限只为防框架目录无限解压，正常 IPA 用不到
      tried++;
      final b = _tryExtract(zr, e, budget, notes: notes);
      if (b == null || !isMachOMagic(b)) continue;
      final mi = parseMacho(b);
      if (mi == null) continue;
      if (strings.isEmpty) strings = mi.strings;
      if (functions.isEmpty) functions = mi.symbols;
      if (primary == null) {
        primary = b;
        primaryName = e.name;
      }
      if (mi.text != null && mi.arch == 'arm64') {
        arch = mi.arch;
        text = mi.text;
      }
    }
  }

  final pkg = manifest != null ? _axmlPackage(manifest) : '';
  List<AsmInsn> dis = [];
  if (text != null && arch == 'arm64') {
    dis = disasmAArch64(text.bytes, text.addr, max: 20000);
  }

  final a = Analysis(
    title: pkg.isNotEmpty ? pkg : fileName,
    arch: arch.isEmpty ? '未知' : arch,
    size: fileSize,
    modules: modules,
    strings: strings,
    functions: functions,
    text: text,
    rawPrimary: primary ?? Uint8List(0),
    primaryName: primaryName.isEmpty ? fileName : primaryName,
    notes: notes,
  );
  return AnalysisResult(a, dis, buildCfg(dis));
}

/// IPA 里「值得当主模块试」的路径优先级，数字越小越先试，9 = 不试。
/// 0/1：`Payload/X.app/X`（文件名与 app 同名最优先，这正是砸壳主二进制）；
/// 2：`Payload/X.app/Frameworks/Y.framework/Y`；3：任意 `.dylib`。
int _ipaBinRank(String n) {
  final p = n.split('/');
  if (n.startsWith('Payload/')) {
    if (p.length == 3 && p[1].endsWith('.app') && !p[2].contains('.')) {
      final appName = p[1].substring(0, p[1].length - 4);
      return p[2] == appName ? 0 : 1;
    }
    if (p.length == 5 && p[2] == 'Frameworks' && p[3].endsWith('.framework') && !p[4].contains('.')) {
      return 2;
    }
  }
  if (n.endsWith('.dylib')) return 3;
  return 9;
}

/// 单条目解压：单条目超限或结构错只跳过该条目（并记一条提示）；
/// 只有总预算超限才当炸弹抛出去。
Uint8List? _tryExtract(
  ZipReader zr,
  ZipEntry e,
  UnzipBudget budget, {
  int maxOut = kMaxEntryBytes,
  List<String>? notes,
}) {
  try {
    return zr.extract(e, budget, maxOut: maxOut);
  } on EntryTooLargeException {
    notes?.add('已跳过超大条目：${e.name}（单条目超过 ${(maxOut / 1048576).toStringAsFixed(0)}MB）');
    return null; // 正常大包里的巨型 .so：跳过，继续找别的
  } on ZipBombException {
    rethrow; // 总预算被吃穿：真炸弹，必须让用户看到「已中止」
  } on ZipFormatException catch (err) {
    notes?.add('已跳过异常条目：${e.name}（$err）');
    return null;
  } catch (_) {
    return null;
  }
}

// ---------- AndroidManifest.xml (AXML) 包名解析 ----------
String _axmlPackage(Uint8List b) {
  try {
    if (b.length < 8) return '';
    final bd = ByteData.sublistView(b);
    int u2(int o) => bd.getUint16(o, Endian.little);
    int u4(int o) => bd.getUint32(o, Endian.little);

    // 定位字符串池 chunk (type 0x0001)
    int chunkStart = -1;
    int q = u2(2);
    while (q + 8 <= b.length) {
      final type = u2(q), size = u4(q + 4);
      if (type == 0x0001) {
        chunkStart = q;
        break;
      }
      if (size <= 0) break;
      q += size;
    }
    if (chunkStart < 0) return '';

    final headerSize = u2(chunkStart + 2); // 字符串偏移数组起点 = chunk + headerSize
    if (headerSize < 8 || headerSize > 256) return '';
    final count = u4(chunkStart + 8);
    final flags = u4(chunkStart + 16);
    final stringsStart = u4(chunkStart + 20);
    final base = chunkStart + stringsStart;
    final isUtf8 = (flags & 0x100) != 0;
    final pool = <String>[];
    for (int i = 0; i < count && i < 200000; i++) {
      final offIdx = chunkStart + headerSize + i * 4;
      if (offIdx + 4 > b.length) break;
      pool.add(_poolStr(b, base + u4(offIdx), isUtf8));
    }
    final chunkSize = u4(chunkStart + 4);
    if (chunkSize <= 0) return '';
    final poolEnd = chunkStart + chunkSize;

    int r = poolEnd;
    while (r + 8 <= b.length) {
      final type = u2(r), size = u4(r + 4);
      if (size <= 0) break;
      if (type == 0x0102) {
        // START_TAG：header 16 字节后是 ext（ns/name/attributeStart/...）
        final nameIdx = u4(r + 20);
        final attrStart = u2(r + 24);
        final attrSize = u2(r + 26);
        final attrCount = u2(r + 28);
        final el = nameIdx < pool.length ? pool[nameIdx] : '';
        if (el == 'manifest' && attrSize >= 20) {
          final ab = r + 16 + attrStart;
          for (int i = 0; i < attrCount; i++) {
            final ao = ab + i * attrSize;
            if (ao + 20 > b.length) break;
            final aName = u4(ao + 4);
            final dataType = b[ao + 15];
            final data = u4(ao + 16); // typedValue.data
            final ns = aName < pool.length ? pool[aName] : '';
            if (ns == 'package' && dataType == 0x03 && data < pool.length) {
              return pool[data];
            }
          }
        }
      }
      r += size;
    }
  } catch (_) {}
  return '';
}

String _poolStr(Uint8List b, int off, bool utf8) {
  if (off < 0 || off >= b.length) return '';
  int idx = off;
  final sb = StringBuffer();
  if (utf8) {
    // UTF-8 池：先 1~2 字节的「字符数」（只用来跳过），后面才是 UTF-8 字节数
    final c0 = b[idx];
    if ((c0 & 0x80) != 0) {
      if (idx + 1 >= b.length) return '';
      idx += 2;
    } else {
      idx += 1;
    }
    if (idx >= b.length) return '';
    // 第二个变长整数是 UTF-8 字节数，用它界定读取范围；用字符数会把非 ASCII 截断
    final c1 = b[idx];
    int byteLen;
    if ((c1 & 0x80) != 0) {
      if (idx + 1 >= b.length) return '';
      byteLen = ((c1 & 0x7F) << 8) | b[idx + 1];
      idx += 2;
    } else {
      byteLen = c1;
      idx += 1;
    }
    final end = idx + byteLen;
    int i = idx;
    while (i < end && i < b.length && sb.length < 512) {
      final c = b[i];
      if (c < 0x80) {
        sb.writeCharCode(c);
        i++;
      } else if ((c & 0xE0) == 0xC0 && i + 1 < b.length) {
        sb.writeCharCode(((c & 0x1F) << 6) | (b[i + 1] & 0x3F));
        i += 2;
      } else if ((c & 0xF0) == 0xE0 && i + 2 < b.length) {
        sb.writeCharCode(((c & 0x0F) << 12) | ((b[i + 1] & 0x3F) << 6) | (b[i + 2] & 0x3F));
        i += 3;
      } else {
        i++;
      }
    }
    return sb.toString();
  }
  // UTF-16 池：长度是 u16；0x8000 置位表示「后面还有 u16 高位」，长度按 15 位拼接
  if (idx + 1 >= b.length) return '';
  final c0 = b[idx] | (b[idx + 1] << 8);
  int len;
  if ((c0 & 0x8000) != 0) {
    if (idx + 3 >= b.length) return '';
    len = ((b[idx + 2] | (b[idx + 3] << 8)) << 15) | (c0 & 0x7FFF);
    idx += 4;
  } else {
    len = c0;
    idx += 2;
  }
  for (int i = 0; i < len && idx + i * 2 + 1 < b.length && sb.length < 512; i++) {
    sb.writeCharCode(b[idx + i * 2] | (b[idx + i * 2 + 1] << 8));
  }
  return sb.toString();
}
