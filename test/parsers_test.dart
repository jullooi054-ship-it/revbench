import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:revbench/services/analyzer.dart';
import 'package:revbench/services/elf_parser.dart';
import 'package:revbench/services/macho_parser.dart';
import 'package:revbench/services/zip_reader.dart';
import 'fixtures.dart';

void main() {
  group('ZIP 读取器', () {
    test('stored 条目能原样取回', () {
      final z = buildZip([
        ZipSpec('a.txt', Uint8List.fromList(utf8.encode('hello'))),
      ]);
      final zr = ZipReader.openBytes(z);
      expect(zr.entries.length, 1);
      final out = zr.extract(zr.entries.first, UnzipBudget(1024));
      expect(utf8.decode(out), 'hello');
    });

    test('deflate 条目能流式解压出完整内容', () {
      final raw = Uint8List(100000);
      final z = buildZip([ZipSpec('a.bin', raw)], deflate: true);
      final zr = ZipReader.openBytes(z);
      expect(zr.entries.first.compSize, lessThan(raw.length ~/ 10));
      final out = zr.extract(zr.entries.first, UnzipBudget(200000));
      expect(out.length, raw.length);
    });

    test('多个条目的名字与内容一一对应', () {
      final z = buildZip([
        ZipSpec('lib/arm64-v8a/a.so', Uint8List.fromList([1, 2, 3])),
        ZipSpec('AndroidManifest.xml', Uint8List.fromList([4, 5])),
      ]);
      final zr = ZipReader.openBytes(z);
      expect(zr.entries.map((e) => e.name).toList(),
          ['lib/arm64-v8a/a.so', 'AndroidManifest.xml']);
      expect(zr.extract(zr.entries[0], UnzipBudget(64)), [1, 2, 3]);
      expect(zr.extract(zr.entries[1], UnzipBudget(64)), [4, 5]);
    });
  });

  group('ZIP64', () {
    test('EOCD 里目录偏移是 0xFFFFFFFF 时仍能解析（不再直接放弃）', () {
      final z = buildZip64([
        ZipSpec('x.txt', Uint8List.fromList(utf8.encode('zip64'))),
      ]);
      final zr = ZipReader.openBytes(z);
      expect(zr.entries.length, 1);
      expect(zr.entries.first.name, 'x.txt');
      expect(utf8.decode(zr.extract(zr.entries.first, UnzipBudget(1024))), 'zip64');
    });
  });

  group('zip 炸弹防护', () {
    test('中央目录伪报 uncompressedSize 也拦得住：按真实解压字节累计', () {
      // 1MB 全 0，deflate 后约 1KB；中央目录里却把解压后大小伪报成 100 字节
      final bomb = buildZip(
        [ZipSpec('bomb.bin', Uint8List(1024 * 1024))],
        deflate: true,
        fakeUncompSize: 100,
      );
      final zr = ZipReader.openBytes(bomb);
      final e = zr.entries.first;
      expect(e.compSize, lessThan(10240)); // 压缩后确实很小
      // 预算 64KB < 真实 1MB：必须在解压途中抛，而不是先全解开再判断
      final budget = UnzipBudget(64 * 1024);
      expect(() => zr.extract(e, budget), throwsA(isA<ZipBombException>()));
      // 抛的时候只吃了预算上限附近，没有把 1MB 全解出来
      expect(budget.used, lessThanOrEqualTo(64 * 1024 + 64 * 1024));
    });

    test('预算足够但声明低报且无 CRC：完整性校验拒绝（D1）', () {
      // 与上一条同一份数据：预算够了不会抛炸弹异常，但声明 100 < 实际 1MB
      // 且 CRC=0 无从交叉验证，长度等值校验必须拒绝，不能静默接受。
      final bomb = buildZip(
        [ZipSpec('bomb.bin', Uint8List(1024 * 1024))],
        deflate: true,
        fakeUncompSize: 100,
      );
      final zr = ZipReader.openBytes(bomb);
      expect(() => zr.extract(zr.entries.first, UnzipBudget(4 * 1024 * 1024)),
          throwsA(isA<ZipFormatException>()));
    });

    test('compSize 被伪报成 2GB 时先做边界检查，不按伪报值分配内存', () {
      final z = buildZip(
        [ZipSpec('a.bin', Uint8List.fromList([1, 2, 3]))],
        fakeCompSize: 0x7FFFFFFF,
      );
      final zr = ZipReader.openBytes(z);
      final e = zr.entries.first;
      expect(e.compSize, 0x7FFFFFFF);
      // 越界检查在前，所以是 ZipFormatException，而不是 OOM 或 RangeError
      expect(() => zr.extract(e, UnzipBudget(1024)), throwsA(isA<ZipFormatException>()));
    });
  });

  group('ELF64 符号表', () {
    test('.symtab 里只留落在 .text 内的 STT_FUNC，并带真实地址', () {
      final elf = parseElf(buildElf64Arm64());
      expect(elf, isNotNull);
      expect(elf!.machine, 'arm64');
      expect(elf.section('.text'), isNotNull);
      expect(elf.funcs.length, 2);
      expect(elf.funcs[0].name, 'func_a');
      expect(elf.funcs[0].addr, 0x1000);
      expect(elf.funcs[1].name, 'func_b');
      expect(elf.funcs[1].addr, 0x1008);
      // N_UNDEF 的外部引用必须被过滤掉
      expect(elf.funcs.any((f) => f.name == 'undef_b'), isFalse);
      expect(elf.funcs.every((f) => f.hasAddr), isTrue);
    });

    test('截断的 ELF 不抛异常', () {
      final full = buildElf64Arm64();
      final cut = Uint8List.sublistView(full, 0, 0x40);
      expect(() => parseElf(cut), returnsNormally);
    });
  });

  group('Mach-O（FAT 通用二进制）', () {
    test('魔数判定认得 FAT，且不被 Java class 骗过', () {
      expect(isMachOMagic(buildFatMacho()), isTrue);

      // Java .class：大端 0xCAFEBABE，后跟 minor/major 版本号（nfat_arch=52 不合理）
      final cls = Uint8List(4096);
      cls.setRange(0, 4, [0xCA, 0xFE, 0xBA, 0xBE]);
      cls.setRange(4, 8, [0x00, 0x00, 0x00, 0x34]);
      expect(isMachOMagic(cls), isFalse);

      // 伪造 nfat_arch=1，但架构 cputype 是乱码 → 仍然不是 Mach-O
      final fake = Uint8List(4096);
      fake.setRange(0, 4, [0xCA, 0xFE, 0xBA, 0xBE]);
      fake.setRange(4, 8, [0x00, 0x00, 0x00, 0x01]);
      fake.setRange(8, 12, [0x12, 0x34, 0x56, 0x78]);
      expect(isMachOMagic(fake), isFalse);
    });

    test('FAT slice 的 base 被加上：__text 取到的是 arm64 slice 里的真字节', () {
      final mi = parseMacho(buildFatMacho());
      expect(mi, isNotNull);
      expect(mi!.arch, 'arm64');
      expect(mi.text, isNotNull);
      expect(mi.text!.addr, 0x100001000);
      expect(mi.text!.bytes.length, 16);
      // 没有加 base 时会读到 FAT 头之后的零区，这 4 字节就是判据
      expect(mi.text!.bytes.sublist(0, 4), [0x20, 0x00, 0x40, 0x39]);
    });

    test('LC_SYMTAB 只留 N_SECT，丢掉 N_UNDF', () {
      final mi = parseMacho(buildFatMacho())!;
      expect(mi.symbols.length, 1);
      expect(mi.symbols.first.name, '_main');
      expect(mi.symbols.first.addr, 0x100001000);
      expect(mi.symbols.any((s) => s.name == '_printf'), isFalse);
    });
  });

  group('端到端：APK', () {
    test('包名 + arm64 架构 + 函数带地址 + 反汇编 + CFG 全都出来', () {
      final apk = buildZip([
        ZipSpec('AndroidManifest.xml', buildAxml()),
        ZipSpec('lib/arm64-v8a/libtest.so', buildElf64Arm64()),
      ]);
      final r = analyzeBytes(apk, 'test.apk');
      expect(r.analysis.title, 'com.test.app'); // AXML 字符串池偏移按 headerSize 取
      expect(r.analysis.arch, 'arm64');
      expect(r.analysis.modules, contains('lib/arm64-v8a/libtest.so'));
      expect(r.analysis.functions.map((f) => f.name).toList(), ['func_a', 'func_b']);
      expect(r.analysis.functions.every((f) => f.hasAddr), isTrue);
      expect(r.disasm.length, 4);
      expect(r.disasm.first.text, 'ldrb w0, [x1]');
      expect(r.cfg, isNotEmpty);
    });

    test('预算内的压缩包能正常分析（防护不误伤正常样本）', () {
      final apk = buildZip(
        [ZipSpec('assets/blob.bin', Uint8List(1024 * 1024))],
        deflate: true,
        fakeUncompSize: 64, // 伪报低报也不影响：按真实字节算，1MB 在 200MB 预算内
      );
      expect(() => analyzeBytes(apk, 'ok.apk'), returnsNormally);
    });
  });

  group('端到端：IPA（主二进制无扩展名）', () {
    test('按结构而不是扩展名认主二进制，能出 arm64 反汇编与符号', () {
      final ipa = buildZip([
        ZipSpec('Payload/Test.app/Test', buildFatMacho()),
      ]);
      final r = analyzeBytes(ipa, 'test.ipa');
      expect(r.analysis.arch, 'arm64');
      expect(r.disasm.length, 4);
      expect(r.analysis.functions.length, 1);
      expect(r.analysis.functions.first.name, '_main');
      expect(r.disasm.first.text, 'ldrb w0, [x1]');
    });
  });
}
