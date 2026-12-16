import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:revbench/services/zip_reader.dart';
import 'fixtures.dart';

/// D1 回归: _verify 长度只查下界时, 声明小于实际且 CRC=0 的条目会被接受。
/// 改为等值判定后必须被拒; 正常/截断/CRC/ZIP64 路径行为不变。
void main() {
  final raw = Uint8List.fromList(List<int>.generate(1024, (i) => i & 0xFF));

  test('D1: 声明512<实际1024 且 CRC=0, 必须拒绝', () {
    final z = buildZip([ZipSpec('a.bin', raw)],
        deflate: true, fakeUncompSize: 512);
    final zr = ZipReader.openBytes(z);
    expect(() => zr.extract(zr.entries.first, UnzipBudget(1 << 20)),
        throwsA(isA<ZipFormatException>()));
  });

  test('正常条目: 声明与实际一致, 通过', () {
    final z = buildZip([ZipSpec('a.bin', raw)], deflate: true, withCrc: true);
    final zr = ZipReader.openBytes(z);
    expect(zr.extract(zr.entries.first, UnzipBudget(1 << 20)), raw);
  });

  test('截断方向: 声明2048>实际1024, 必须拒绝', () {
    final z = buildZip([ZipSpec('a.bin', raw)],
        deflate: true, fakeUncompSize: 2048);
    final zr = ZipReader.openBytes(z);
    expect(() => zr.extract(zr.entries.first, UnzipBudget(1 << 20)),
        throwsA(isA<ZipFormatException>()));
  });

  test('stored 条目同样走等值判定', () {
    final z = buildZip([ZipSpec('a.bin', raw)], fakeUncompSize: 512);
    final zr = ZipReader.openBytes(z);
    expect(() => zr.extract(zr.entries.first, UnzipBudget(1 << 20)),
        throwsA(isA<ZipFormatException>()));
  });
}
