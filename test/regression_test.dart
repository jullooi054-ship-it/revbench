import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:revbench/services/aarch64.dart';
import 'package:revbench/services/analyzer.dart';
import 'package:revbench/services/zip_reader.dart';
import 'fixtures.dart';

/// S5 审查官用探针抓出来的 8 个真缺陷，逐条钉成回归断言。
/// 每条都在修之前复现过，修之后必须保持绿。

List<int> _le16(int v) => [v & 0xFF, (v >> 8) & 0xFF];
List<int> _le32(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

String one(int w) {
  final b = ByteData(4);
  b.setUint32(0, w, Endian.little);
  return disasmAArch64(b.buffer.asUint8List(), 0x1000).first.text;
}

/// 造一个 deflate 数据被砍掉尾部的 zip（中央目录仍声明完整大小）。
Uint8List buildTruncatedZip() {
  final raw = Uint8List(200000);
  final comp = ZLibEncoder(raw: true).convert(raw);
  final cut = comp.sublist(0, comp.length - 8);
  final name = utf8.encode('t.bin');
  final b = BytesBuilder()
    ..add(_le32(0x04034b50))
    ..add(_le16(20))
    ..add(_le16(0))
    ..add(_le16(8))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le32(0))
    ..add(_le32(cut.length))
    ..add(_le32(raw.length))
    ..add(_le16(name.length))
    ..add(_le16(0))
    ..add(name)
    ..add(cut);
  final cdOff = b.length;
  b
    ..add(_le32(0x02014b50))
    ..add(_le16(20))
    ..add(_le16(20))
    ..add(_le16(0))
    ..add(_le16(8))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le32(0))
    ..add(_le32(cut.length))
    ..add(_le32(raw.length))
    ..add(_le16(name.length))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le32(0))
    ..add(_le32(0))
    ..add(name);
  final cdLen = b.length - cdOff;
  b
    ..add(_le32(0x06054b50))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(1))
    ..add(_le16(1))
    ..add(_le32(cdLen))
    ..add(_le32(cdOff))
    ..add(_le16(0));
  return b.toBytes();
}

/// 造一个字符串池用 UTF-8（flags=0x100）的 AXML，包名含中文。
Uint8List buildAxmlUtf8(String pkg) {
  final strings = ['manifest', 'package', pkg];
  final poolData = <int>[];
  final offsets = <int>[];
  for (final s in strings) {
    final bytes = utf8.encode(s);
    offsets.add(poolData.length);
    poolData.add(s.length); // UTF-16 字符数
    poolData.add(bytes.length); // UTF-8 字节数（解析器要用这个）
    poolData.addAll(bytes);
  }
  const poolHeaderSize = 0x1C;
  final stringsStart = poolHeaderSize + strings.length * 4;
  final poolSize = stringsStart + poolData.length;
  final pool = BytesBuilder()
    ..add(_le16(0x0001))
    ..add(_le16(poolHeaderSize))
    ..add(_le32(poolSize))
    ..add(_le32(strings.length))
    ..add(_le32(0))
    ..add(_le32(0x100)) // UTF-8_FLAG
    ..add(_le32(stringsStart))
    ..add(_le32(0));
  for (final o in offsets) {
    pool.add(_le32(o));
  }
  pool.add(poolData);

  const tagSize = 16 + 20 + 20;
  final tag = BytesBuilder()
    ..add(_le16(0x0102))
    ..add(_le16(16))
    ..add(_le32(tagSize))
    ..add(_le32(1))
    ..add(_le32(0xFFFFFFFF))
    ..add(_le32(0xFFFFFFFF))
    ..add(_le32(0))
    ..add(_le16(20))
    ..add(_le16(20))
    ..add(_le16(1))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le32(0xFFFFFFFF))
    ..add(_le32(1))
    ..add(_le32(0xFFFFFFFF))
    ..add(_le16(8))
    ..add([0, 0x03])
    ..add(_le32(2));

  final out = BytesBuilder()
    ..add(_le16(0x0003))
    ..add(_le16(8))
    ..add(_le32(8 + pool.length + tag.length))
    ..add(pool.toBytes())
    ..add(tag.toBytes());
  return out.toBytes();
}

void main() {
  group('回归 · AArch64 寄存器语义', () {
    test('ADD/SUB 立即数 S=1 且 Rd=31 折叠成 cmp/cmn（不是 subs sp）', () {
      expect(one(0xF100401F), 'cmp x0, #16'); // subs xzr, x0, #16
      expect(one(0xB100401F), 'cmn x0, #16'); // adds xzr, x0, #16
      expect(one(0x7100001F), 'cmp w0, #0');
    });

    test('S=0 时 Rd=31 才是 sp', () {
      expect(one(0xD10043FF), 'sub sp, sp, #16');
    });

    test('LDR/STR 基址 31 号是 sp，目标 31 号是 zr', () {
      expect(one(0xF94003E0), 'ldr x0, [sp]');
      expect(one(0xF940041F), 'ldr xzr, [x0, #8]');
    });

    test('ADD/SUB 移位寄存器形式的 31 号是 zr，不是 sp', () {
      expect(one(0x8B0000FF), 'add xzr, x7, x0');
    });

    test('blr 必须解出来（间接调用最常见）', () {
      expect(one(0xD63F0220), 'blr x17');
    });
  });

  group('回归 · ZIP 边界', () {
    test('CRC32 算法自检（与 zlib 已知值一致）', () {
      expect(crc32Of(utf8.encode('123456789')), 0xCBF43926);
      expect(crc32Of(<int>[]), 0);
    });

    test('中央目录带正确 CRC32 时正常解出', () {
      final payload = Uint8List.fromList(utf8.encode('hello crc'));
      final z = buildZip([ZipSpec('c.txt', payload)], deflate: true, withCrc: true);
      final zr = ZipReader.openBytes(z);
      final out = zr.extract(zr.entries.first, UnzipBudget(4096));
      expect(utf8.decode(out), 'hello crc');
    });

    test('CRC32 对不上时抛异常（长度一样但内容坏了也能抓）', () {
      final payload = Uint8List.fromList(utf8.encode('hello crc'));
      final z = buildZip([ZipSpec('c.txt', payload)], deflate: true, withCrc: true);
      // 把中央目录里的 CRC 字段改坏（central header 偏移 46 起，crc 在 +16）
      final eocd = z.length - 22;
      final cdOff = z[eocd + 16] | (z[eocd + 17] << 8) | (z[eocd + 18] << 16) | (z[eocd + 19] << 24);
      final bad = Uint8List.fromList(z);
      bad[cdOff + 16] ^= 0xFF;
      final zr = ZipReader.openBytes(bad);
      expect(() => zr.extract(zr.entries.first, UnzipBudget(4096)),
          throwsA(isA<ZipFormatException>()));
    });

    test('deflate 流被截断时抛异常，不静默返回半截', () {
      final z = buildTruncatedZip();
      final zr = ZipReader.openBytes(z);
      expect(
        () => zr.extract(zr.entries.first, UnzipBudget(400000)),
        throwsA(isA<ZipFormatException>()),
      );
    });

    test('keep=false 的探测式解压不因长度判定而抛', () {
      final z = buildTruncatedZip();
      final zr = ZipReader.openBytes(z);
      expect(
        () => zr.extract(zr.entries.first, UnzipBudget(400000), keep: false),
        returnsNormally,
      );
    });

    test('EOCD 注释里伪造 PK\\x05\\x06 时仍能找到真 EOCD', () {
      final z = buildZip([ZipSpec('a.txt', Uint8List.fromList(utf8.encode('hello')))]);
      final comment = <int>[0x50, 0x4B, 0x05, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
      comment.addAll(List<int>.filled(64 - comment.length, 0x41));
      final b = BytesBuilder()
        ..add(z.sublist(0, z.length - 2))
        ..add(_le16(comment.length))
        ..add(comment);
      final zr = ZipReader.openBytes(b.toBytes());
      expect(zr.entries.length, 1);
      expect(utf8.decode(zr.extract(zr.entries.first, UnzipBudget(1024))), 'hello');
    });
  });

  group('回归 · 解压预算与候选顺序', () {
    test('先放一个 180MB 的 x86_64 .so，arm64 的仍能分析出来', () {
      final elf = buildElf64Arm64();
      final x86 = Uint8List.fromList(elf);
      x86[0x12] = 62; // e_machine = x86_64
      x86[0x13] = 0;
      final big = BytesBuilder()
        ..add(x86)
        ..add(Uint8List(180 * 1024 * 1024));
      final arm = BytesBuilder()
        ..add(elf)
        ..add(Uint8List(30 * 1024 * 1024));
      final apk = buildZip([
        ZipSpec('lib/x86_64/liba.so', big.takeBytes()),
        ZipSpec('lib/arm64-v8a/libb.so', arm.takeBytes()),
      ], deflate: true);
      final r = analyzeBytes(apk, 'legit.apk');
      expect(r.analysis.arch, 'arm64');
      expect(r.analysis.functions.map((f) => f.name).toList(), ['func_a', 'func_b']);
    });

    test('IPA 里真主二进制排在候选第 10 位也能被找到', () {
      final files = <ZipSpec>[];
      for (int i = 1; i <= 9; i++) {
        files.add(ZipSpec('Payload/A.app/f$i', Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8])));
      }
      files.add(ZipSpec('Payload/A.app/A', buildFatMacho())); // 与 app 同名 → 优先级 0
      final r = analyzeBytes(buildZip(files), 'x.ipa');
      expect(r.analysis.arch, 'arm64');
      expect(r.disasm.length, 4);
      expect(r.analysis.functions.first.name, '_main');
    });
  });

  group('回归 · AXML', () {
    test('UTF-8 字符串池里的非 ASCII 包名不被截断', () {
      final apk = buildZip([ZipSpec('AndroidManifest.xml', buildAxmlUtf8('com.测试.app'))]);
      final r = analyzeBytes(apk, 'utf8pool.apk');
      expect(r.analysis.title, 'com.测试.app');
    });
  });
}
