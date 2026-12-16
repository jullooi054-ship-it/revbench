import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 解压预算超限：疑似 zip 炸弹，立即中止。
class ZipBombException implements Exception {
  final String message;
  ZipBombException(this.message);
  @override
  String toString() => message;
}

/// zip 结构非法（截断、签名错、加密条目等）。
class ZipFormatException implements Exception {
  final String message;
  ZipFormatException(this.message);
  @override
  String toString() => message;
}

/// 单条目解压超过本条目的上限。这**不是**炸弹：正常大包里的 .so 可能几十 MB，
/// 调用方应当跳过该条目继续分析，而不是把整包判死。
class EntryTooLargeException implements Exception {
  final String message;
  EntryTooLargeException(this.message);
  @override
  String toString() => message;
}

/// 一条中央目录记录。字段全部来自中央目录，**大小一律不可信**，
/// 真实解压字节数只由 [UnzipBudget] 在流式解压时累计。
class ZipEntry {
  final String name;
  final int method; // 0=stored, 8=deflate
  final int compSize; // 压缩后大小（用于定位读取长度）
  final int uncompSize; // 声明解压后大小（只用来发现截断，不当安全判据）
  final int crc32; // 中央目录里的 CRC32（0 表示未写，跳过校验）
  final int localOffset; // local file header 在文件中的绝对偏移
  final bool encrypted;
  ZipEntry(this.name, this.method, this.compSize, this.uncompSize, this.crc32, this.localOffset,
      this.encrypted);
  bool get isDir => name.endsWith('/');
  bool get supported => !encrypted && (method == 0 || method == 8);
}

/// CRC32（IEEE 802.3，与 zip 用的多项式一致）。
final List<int> _crcTable = List<int>.generate(256, (n) {
  int c = n;
  for (int k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
  }
  return c;
});

int _crc32(Uint8List data) {
  int c = 0xFFFFFFFF;
  for (int i = 0; i < data.length; i++) {
    c = _crcTable[(c ^ data[i]) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// 解压字节预算。每次真实产出字节都过一遍，超限立刻抛，不留给 OOM 机会。
class UnzipBudget {
  final int limit;
  int used = 0;
  UnzipBudget(this.limit);
  void consume(int n) {
    used += n;
    if (used > limit) {
      throw ZipBombException(
          '实际解压已超过 ${(limit / 1048576).toStringAsFixed(0)}MB 上限，疑似 zip 炸弹，已中止');
    }
  }
}

/// 随机读源：文件或内存，同一套解析逻辑。
abstract class _Source {
  int get length;
  Uint8List readAt(int off, int n);
  void close();
}

class _FileSource implements _Source {
  final RandomAccessFile _raf;
  @override
  final int length;
  _FileSource(this._raf, this.length);

  @override
  Uint8List readAt(int off, int n) {
    if (off < 0 || n < 0 || off + n > length) {
      throw ZipFormatException('zip 结构越界：off=$off n=$n len=$length');
    }
    final out = Uint8List(n);
    _raf.setPositionSync(off);
    int got = 0;
    while (got < n) {
      final r = _raf.readIntoSync(out, got, n);
      if (r <= 0) throw ZipFormatException('zip 文件被截断：off=$off n=$n');
      got += r;
    }
    return out;
  }

  @override
  void close() {
    try {
      _raf.closeSync();
    } catch (_) {}
  }
}

class _MemSource implements _Source {
  final Uint8List _b;
  _MemSource(this._b);
  @override
  int get length => _b.length;

  @override
  Uint8List readAt(int off, int n) {
    if (off < 0 || n < 0 || off + n > _b.length) {
      throw ZipFormatException('zip 结构越界：off=$off n=$n len=${_b.length}');
    }
    return Uint8List.sublistView(_b, off, off + n);
  }

  @override
  void close() {}
}

/// 把 inflate 出来的块喂进预算与可选收集器。
/// 两层限制：单条目上限（超了抛 [EntryTooLargeException]，调用方跳过该条目）
/// 与全局预算（超了抛 [ZipBombException]，这是真炸弹，必须中止）。
class _CapSink implements Sink<List<int>> {
  final BytesBuilder? keep;
  final UnzipBudget budget;
  final int maxOut;
  int entryOut = 0;
  _CapSink(this.keep, this.budget, this.maxOut);
  @override
  void add(List<int> data) {
    // 先计总预算：真炸弹（累计解压超总预算）必须在单条目上限之前抛，
    // 否则「多条巨型条目」会被当成「单条太大」静默跳过。
    budget.consume(data.length);
    entryOut += data.length;
    if (maxOut > 0 && entryOut > maxOut) {
      throw EntryTooLargeException(
          '单条目解压超过 ${(maxOut / 1048576).toStringAsFixed(0)}MB 上限，已跳过');
    }
    keep?.add(data);
  }

  @override
  void close() {}
}

/// 自己实现的 zip 读取器：
/// 1) 支持 ZIP64（EOCD 里目录偏移 0xFFFFFFFF / 条目数 0xFFFF 不再是死路）；
/// 2) 不信任中央目录声明的 uncompressedSize；
/// 3) 解压一律走流式，边解压边累计真实字节，超限立即抛 [ZipBombException]。
class ZipReader {
  static const int _sigEocd = 0x06054b50;
  static const int _sigCd = 0x02014b50;
  static const int _sigLfh = 0x04034b50;
  static const int _sigZ64Locator = 0x07064b50;
  static const int _sigZ64Eocd = 0x06064b50;
  static const int _maxCdBytes = 64 << 20; // 中央目录本身最多读 64MB
  static const int _maxEntries = 200000;
  static const int _chunk = 64 << 10;

  final _Source _src;
  final List<ZipEntry> entries;
  ZipReader._(this._src, this.entries);

  static ZipReader openFile(String path) {
    final raf = File(path).openSync();
    final len = raf.lengthSync();
    final src = _FileSource(raf, len);
    try {
      return ZipReader._(src, _parse(src));
    } catch (_) {
      src.close();
      rethrow;
    }
  }

  static ZipReader openBytes(Uint8List bytes) {
    final src = _MemSource(bytes);
    return ZipReader._(src, _parse(src));
  }

  void close() => _src.close();

  /// 按名查条目（同名文件可能多条，取第一条）。
  ZipEntry? find(String name) {
    for (final e in entries) {
      if (e.name == name) return e;
    }
    return null;
  }

  /// 流式解压一个条目。返回真实解压字节（keep=false 时只过预算不收集，返回空）。
  /// [maxOut] > 0 时单条目超过它就抛 [EntryTooLargeException]（调用方跳过该条目）；
  /// 全局预算超限抛 [ZipBombException]（真炸弹，中止）。
  Uint8List extract(ZipEntry e, UnzipBudget budget, {bool keep = true, int maxOut = 0}) {
    if (!e.supported) {
      throw ZipFormatException('条目「${e.name}」使用了不支持的压缩方式或已加密');
    }
    if (e.compSize < 0 || e.localOffset < 0) {
      throw ZipFormatException('条目「${e.name}」偏移/长度非法');
    }
    // local file header：30 字节 + 文件名 + extra，数据紧随其后
    final lfh = _src.readAt(e.localOffset, 30);
    if (_u4(lfh, 0) != _sigLfh) {
      throw ZipFormatException('条目「${e.name}」local header 签名错');
    }
    final nameLen = _u2(lfh, 26);
    final extraLen = _u2(lfh, 28);
    final dataOff = e.localOffset + 30 + nameLen + extraLen;
    if (dataOff < 0 || dataOff > _src.length) {
      throw ZipFormatException('条目「${e.name}」数据区越界');
    }
    if (e.method == 0) {
      final out = _readStored(dataOff, e.compSize, budget, keep, maxOut);
      _verify(e, out, keep);
      return out;
    }
    final out = _inflate(dataOff, e.compSize, budget, keep, maxOut);
    _verify(e, out, keep);
    return out;
  }

  /// 完整性校验（只在收集了内容时做，keep=false 的探测式解压不判）。
  /// 1) 长度等值：真实解压长度必须等于中央目录声明值，短了是截断（deflate 流被砍时 ZLibDecoder 会安静返回半截），长了是声明与内容对不上（CRC 为 0 跳过比较时靠这条把关）；
  /// 2) CRC32：长度对得上但内容坏了（bit rot、部分写坏、尺寸字段写错）也能抓出来。
  /// 声明值本身不可信，所以 0 与 0xFFFFFFFF 哨兵一律跳过。
  void _verify(ZipEntry e, Uint8List got, bool keep) {
    if (!keep) return;
    if (e.uncompSize > 0 && e.uncompSize != 0xFFFFFFFF && got.length != e.uncompSize) {
      throw ZipFormatException(
          '条目「${e.name}」长度与声明不一致：声明 ${e.uncompSize} 字节，实际解出 ${got.length}');
    }
    if (e.crc32 != 0 && got.isNotEmpty && _crc32(got) != e.crc32) {
      throw ZipFormatException('条目「${e.name}」CRC32 校验失败：解出的内容与中央目录不一致');
    }
  }

  Uint8List _readStored(int off, int size, UnzipBudget budget, bool keep, int maxOut) {
    // 先做边界检查再分配：compSize 被伪报成巨大值时这里就拦住，
    // 不会因为 Uint8List(size) 先吃掉一块大内存。
    if (off < 0 || size < 0 || off + size > _src.length) {
      throw ZipFormatException('条目数据区越界：off=$off size=$size len=${_src.length}');
    }
    final builder = keep ? BytesBuilder(copy: false) : null;
    int done = 0;
    while (done < size) {
      final n = (size - done) < _chunk ? (size - done) : _chunk;
      final blk = _src.readAt(off + done, n);
      // 与 deflate 路径同序：先计总预算（真炸弹在这里抛），再查单条目上限
      budget.consume(n);
      if (maxOut > 0 && done + n > maxOut) {
        throw EntryTooLargeException(
            '单条目解压超过 ${(maxOut / 1048576).toStringAsFixed(0)}MB 上限，已跳过');
      }
      builder?.add(blk);
      done += n;
    }
    return builder?.takeBytes() ?? Uint8List(0);
  }

  Uint8List _inflate(int off, int compSize, UnzipBudget budget, bool keep, int maxOut) {
    final builder = keep ? BytesBuilder(copy: false) : null;
    final sink = _CapSink(builder, budget, maxOut);
    final dec = ZLibDecoder(raw: true).startChunkedConversion(sink);
    int left = compSize;
    int pos = off;
    while (left > 0) {
      final n = left < _chunk ? left : _chunk;
      final blk = _src.readAt(pos, n);
      dec.add(blk);
      pos += n;
      left -= n;
    }
    dec.close();
    return builder?.takeBytes() ?? Uint8List(0);
  }

  // ---------------- 解析 ----------------

  static List<ZipEntry> _parse(_Source src) {
    final len = src.length;
    if (len < 22) throw ZipFormatException('文件太小，不是 zip');
    // EOCD 在末尾最多 65557 字节内（注释最长 65535）
    final tailLen = len < 65557 ? len : 65557;
    final tailStart = len - tailLen;
    final tail = src.readAt(tailStart, tailLen);
    int eocdInTail = -1;
    // 从末尾往前找，并且要求「EOCD 位置 + 22 + 注释长度 == 文件尾」。
    // 只认签名会被注释里伪造的 PK\x05\x06 骗到，这条校验把它挡掉。
    for (int i = tail.length - 22; i >= 0; i--) {
      if (_u4(tail, i) != _sigEocd) continue;
      final commentLen = _u2(tail, i + 20);
      if (i + 22 + commentLen != tail.length) continue;
      eocdInTail = i;
      break;
    }
    if (eocdInTail < 0) throw ZipFormatException('找不到 zip 中央目录结尾（EOCD）');

    final eocdAbs = tailStart + eocdInTail;
    int entriesTotal = _u2(tail, eocdInTail + 10);
    int cdSize = _u4(tail, eocdInTail + 12);
    int cdOffset = _u4(tail, eocdInTail + 16);
    final cdDisk = _u2(tail, eocdInTail + 4);
    final cdDiskNo = _u2(tail, eocdInTail + 6);
    if (cdDisk != 0 || cdDiskNo != 0) throw ZipFormatException('不支持分卷 zip');

    // ZIP64：偏移 0xFFFFFFFF 或条目数 0xFFFF 时读 ZIP64 EOCD，而不是直接放弃
    final needZip64 = cdOffset == 0xFFFFFFFF || cdSize == 0xFFFFFFFF || entriesTotal == 0xFFFF;
    if (needZip64) {
      final locAbs = eocdAbs - 20;
      if (locAbs < 0) throw ZipFormatException('ZIP64 定位器越界');
      final loc = src.readAt(locAbs, 20);
      if (_u4(loc, 0) != _sigZ64Locator) throw ZipFormatException('ZIP64 EOCD 定位器签名错');
      final z64Off = _u8(loc, 8);
      if (z64Off < 0 || z64Off + 56 > len) throw ZipFormatException('ZIP64 EOCD 偏移越界');
      final z64 = src.readAt(z64Off, 56);
      if (_u4(z64, 0) != _sigZ64Eocd) throw ZipFormatException('ZIP64 EOCD 签名错');
      entriesTotal = _u8(z64, 32);
      cdSize = _u8(z64, 40);
      cdOffset = _u8(z64, 48);
    }
    if (entriesTotal < 0 || entriesTotal > _maxEntries) {
      throw ZipFormatException('条目数 $entriesTotal 不合理');
    }
    if (cdSize <= 0 || cdSize > _maxCdBytes) {
      throw ZipFormatException('中央目录大小 $cdSize 不合理');
    }
    if (cdOffset < 0 || cdOffset + cdSize > len) {
      throw ZipFormatException('中央目录偏移越界');
    }

    final cd = src.readAt(cdOffset, cdSize);
    final out = <ZipEntry>[];
    int p = 0;
    while (p + 46 <= cd.length && out.length < entriesTotal) {
      if (_u4(cd, p) != _sigCd) break;
      final flags = _u2(cd, p + 8);
      final method = _u2(cd, p + 10);
      int compSize = _u4(cd, p + 20);
      int uncompSize = _u4(cd, p + 24);
      final nameLen = _u2(cd, p + 28);
      final extraLen = _u2(cd, p + 30);
      final commentLen = _u2(cd, p + 32);
      int localOffset = _u4(cd, p + 42);
      if (p + 46 + nameLen + extraLen + commentLen > cd.length) break;
      final nameBytes = Uint8List.sublistView(cd, p + 46, p + 46 + nameLen);
      final name = _decodeName(nameBytes, flags);

      // ZIP64 extra field：0x0001，字段按 uncompSize / compSize / localOffset 顺序出现
      if (uncompSize == 0xFFFFFFFF || compSize == 0xFFFFFFFF || localOffset == 0xFFFFFFFF) {
        int e = p + 46 + nameLen;
        final eEnd = e + extraLen;
        while (e + 4 <= eEnd) {
          final hid = _u2(cd, e);
          final hsz = _u2(cd, e + 2);
          if (hid == 0x0001) {
            int q = e + 4;
            final qEnd = e + 4 + hsz;
            if (uncompSize == 0xFFFFFFFF && q + 8 <= qEnd) {
              uncompSize = _u8(cd, q);
              q += 8;
            }
            if (compSize == 0xFFFFFFFF && q + 8 <= qEnd) {
              compSize = _u8(cd, q);
              q += 8;
            }
            if (localOffset == 0xFFFFFFFF && q + 8 <= qEnd) {
              localOffset = _u8(cd, q);
              q += 8;
            }
          }
          e += 4 + hsz;
        }
      }
      final crc = _u4(cd, p + 16);
      out.add(ZipEntry(name, method, compSize, uncompSize, crc, localOffset, (flags & 0x1) != 0));
      p += 46 + nameLen + extraLen + commentLen;
    }
    if (out.isEmpty) throw ZipFormatException('中央目录里没有可用条目');
    return out;
  }

  static String _decodeName(Uint8List b, int flags) {
    if ((flags & 0x800) != 0) return utf8.decode(b, allowMalformed: true);
    try {
      return utf8.decode(b);
    } catch (_) {
      return latin1.decode(b, allowInvalid: true);
    }
  }

  static int _u2(Uint8List b, int o) => b[o] | (b[o + 1] << 8);

  static int _u4(Uint8List b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

  static int _u8(Uint8List b, int o) => _u4(b, o) + (_u4(b, o + 4) << 32);
}
