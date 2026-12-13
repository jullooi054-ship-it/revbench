import 'dart:typed_data';
import '../models.dart';

// 解析 DEX：抽出字符串与类/方法签名。
// 所有偏移访问都先做边界检查，畸形/截断文件不会抛 RangeError，只会提前 return 已解析部分。
DexInfo parseDex(Uint8List bytes) {
  final strings = <String>[];
  final methods = <DexMethod>[];
  if (bytes.length < 0x70) return DexInfo(strings, methods);
  if (!(bytes[0] == 0x64 && bytes[1] == 0x65 && bytes[2] == 0x78)) return DexInfo(strings, methods);
  final bd = ByteData.sublistView(bytes);
  int u2(int o) => bd.getUint16(o, Endian.little);
  int u4(int o) => bd.getUint32(o, Endian.little);
  bool inRange(int o, int need) => o >= 0 && o + need <= bytes.length;

  final stringIdsSize = u4(0x38), stringIdsOff = u4(0x3C);
  final typeIdsSize = u4(0x40), typeIdsOff = u4(0x44);
  final protoIdsSize = u4(0x48), protoIdsOff = u4(0x4C);
  final methodIdsSize = u4(0x58), methodIdsOff = u4(0x5C);

  final maxStrings = stringIdsSize > 200000 ? 200000 : stringIdsSize;
  for (int i = 0; i < maxStrings; i++) {
    final o = stringIdsOff + i * 4;
    if (!inRange(o, 4)) break;
    final off = u4(o);
    if (off >= bytes.length) continue;
    strings.add(_readMutf8(bytes, off));
  }

  final types = <String>[];
  for (int i = 0; i < typeIdsSize && i < 200000; i++) {
    final o = typeIdsOff + i * 4;
    if (!inRange(o, 4)) break;
    final descIdx = u4(o);
    types.add(descIdx < strings.length ? strings[descIdx] : '?');
  }

  final protos = <String>[];
  for (int i = 0; i < protoIdsSize && i < 200000; i++) {
    final p = protoIdsOff + i * 12;
    if (!inRange(p, 12)) break;
    final retIdx = u4(p + 4);
    final paramsOff = u4(p + 8);
    final ret = retIdx < types.length ? types[retIdx] : '?';
    final params = <String>[];
    if (paramsOff != 0 && inRange(paramsOff, 4)) {
      final size = u4(paramsOff);
      for (int j = 0; j < size && j < 32; j++) {
        final po = paramsOff + 4 + j * 2;
        if (!inRange(po, 2)) break;
        final ti = u2(po);
        params.add(ti < types.length ? types[ti] : '?');
      }
    }
    protos.add('(${params.join(',')})$ret');
  }

  final maxMethods = methodIdsSize > 200000 ? 200000 : methodIdsSize;
  for (int i = 0; i < maxMethods; i++) {
    final m = methodIdsOff + i * 8;
    if (!inRange(m, 8)) break;
    final classIdx = u2(m);
    final protoIdx = u2(m + 2);
    final nameIdx = u4(m + 4);
    methods.add(DexMethod(
      classIdx < types.length ? types[classIdx] : '?',
      nameIdx < strings.length ? strings[nameIdx] : '?',
      protoIdx < protos.length ? protos[protoIdx] : '?',
    ));
  }
  return DexInfo(strings, methods);
}

String _readMutf8(Uint8List b, int off) {
  int idx = off;
  int len = 0, shift = 0;
  while (idx < b.length) {
    final c = b[idx++];
    len |= (c & 0x7F) << shift;
    if ((c & 0x80) == 0) break;
    shift += 7;
    if (shift > 28) return '';
  }
  final out = StringBuffer();
  int i = idx, count = 0;
  while (i < b.length && b[i] != 0 && count < len) {
    final c = b[i];
    if (c < 0x80) {
      out.writeCharCode(c); i++; count++;
    } else if ((c & 0xE0) == 0xC0 && i + 1 < b.length) {
      out.writeCharCode(((c & 0x1F) << 6) | (b[i + 1] & 0x3F)); i += 2; count++;
    } else if ((c & 0xF0) == 0xE0 && i + 2 < b.length) {
      out.writeCharCode(((c & 0x0F) << 12) | ((b[i + 1] & 0x3F) << 6) | (b[i + 2] & 0x3F));
      i += 3; count++;
    } else { i++; }
  }
  return out.toString();
}
