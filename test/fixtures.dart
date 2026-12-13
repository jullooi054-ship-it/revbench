import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 单测用的二进制夹具构造器。全部按格式规范手写字节，不依赖任何第三方打包库，
/// 这样「解析器读出来的东西」和「构造时写进去的东西」是两条独立路径。

List<int> _le16(int v) => [v & 0xFF, (v >> 8) & 0xFF];

List<int> _le32(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

List<int> _le64(int v) => [..._le32(v), ..._le32(v >> 32)];

List<int> _be32(int v) => [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];

/// 与 zip 一致的 CRC32（IEEE 802.3）。
final List<int> _crcTable = List<int>.generate(256, (n) {
  int c = n;
  for (int k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
  }
  return c;
});

int crc32Of(List<int> data) {
  int c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

// ---------------------------------------------------------------- ZIP

class ZipSpec {
  final String name;
  final Uint8List data;
  ZipSpec(this.name, this.data);
}

/// 造一个标准 zip。
/// [fakeUncompSize] 用来**故意伪报**中央目录里的 uncompressedSize（zip 炸弹的典型手法）。
/// [fakeCompSize] 用来伪报压缩后大小（探测实现会不会先按它分配内存）。
Uint8List buildZip(
  List<ZipSpec> files, {
  bool deflate = false,
  int? fakeUncompSize,
  int? fakeCompSize,
  bool withCrc = false,
}) {
  final body = <int>[];
  final central = <int>[];
  for (final f in files) {
    final nameBytes = utf8.encode(f.name);
    final raw = f.data;
    final comp = deflate ? ZLibEncoder(raw: true).convert(raw) : raw;
    final method = deflate ? 8 : 0;
    final localOff = body.length;
    final declared = fakeUncompSize ?? raw.length;
    final declaredComp = fakeCompSize ?? comp.length;
    final crc = withCrc ? crc32Of(raw) : 0;

    body
      ..addAll(_le32(0x04034b50))
      ..addAll(_le16(20))
      ..addAll(_le16(0))
      ..addAll(_le16(method))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le32(crc))
      ..addAll(_le32(declaredComp))
      ..addAll(_le32(declared))
      ..addAll(_le16(nameBytes.length))
      ..addAll(_le16(0))
      ..addAll(nameBytes)
      ..addAll(comp);

    central
      ..addAll(_le32(0x02014b50))
      ..addAll(_le16(20))
      ..addAll(_le16(20))
      ..addAll(_le16(0))
      ..addAll(_le16(method))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le32(crc))
      ..addAll(_le32(declaredComp))
      ..addAll(_le32(declared))
      ..addAll(_le16(nameBytes.length))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le32(0))
      ..addAll(_le32(localOff))
      ..addAll(nameBytes);
  }
  final cdOffset = body.length;
  body.addAll(central);
  body
    ..addAll(_le32(0x06054b50))
    ..addAll(_le16(0))
    ..addAll(_le16(0))
    ..addAll(_le16(files.length))
    ..addAll(_le16(files.length))
    ..addAll(_le32(central.length))
    ..addAll(_le32(cdOffset))
    ..addAll(_le16(0));
  return Uint8List.fromList(body);
}

/// 造一个 ZIP64 结构的包：EOCD 里的目录偏移/条目数全部写 0xFFFFFFFF / 0xFFFF，
/// 真实值放在 ZIP64 EOCD 里。用来证明解析器不会因为「偏移是 0xFFFFFFFF」就放弃防护。
Uint8List buildZip64(List<ZipSpec> files) {
  final body = <int>[];
  final central = <int>[];
  for (final f in files) {
    final nameBytes = utf8.encode(f.name);
    final raw = f.data;
    final localOff = body.length;
    body
      ..addAll(_le32(0x04034b50))
      ..addAll(_le16(45))
      ..addAll(_le16(0))
      ..addAll(_le16(0)) // stored
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le32(0))
      ..addAll(_le32(raw.length))
      ..addAll(_le32(raw.length))
      ..addAll(_le16(nameBytes.length))
      ..addAll(_le16(0))
      ..addAll(nameBytes)
      ..addAll(raw);
    central
      ..addAll(_le32(0x02014b50))
      ..addAll(_le16(45))
      ..addAll(_le16(45))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le32(0))
      ..addAll(_le32(raw.length))
      ..addAll(_le32(raw.length))
      ..addAll(_le16(nameBytes.length))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le16(0))
      ..addAll(_le32(0))
      ..addAll(_le32(localOff))
      ..addAll(nameBytes);
  }
  final cdOffset = body.length;
  body.addAll(central);
  final z64Off = body.length;
  // ZIP64 EOCD（56 字节）
  body
    ..addAll(_le32(0x06064b50))
    ..addAll(_le64(44)) // size of record - 12
    ..addAll(_le16(45))
    ..addAll(_le16(45))
    ..addAll(_le32(0))
    ..addAll(_le32(0))
    ..addAll(_le64(files.length))
    ..addAll(_le64(files.length))
    ..addAll(_le64(central.length))
    ..addAll(_le64(cdOffset));
  // ZIP64 EOCD locator（20 字节）
  body
    ..addAll(_le32(0x07064b50))
    ..addAll(_le32(0))
    ..addAll(_le64(z64Off))
    ..addAll(_le32(1));
  // 普通 EOCD（22 字节）：字段故意写满 0xFF
  body
    ..addAll(_le32(0x06054b50))
    ..addAll(_le16(0))
    ..addAll(_le16(0))
    ..addAll(_le16(0xFFFF))
    ..addAll(_le16(0xFFFF))
    ..addAll(_le32(0xFFFFFFFF))
    ..addAll(_le32(0xFFFFFFFF))
    ..addAll(_le16(0));
  return Uint8List.fromList(body);
}

// ---------------------------------------------------------------- ELF64

/// 造一个最小 aarch64 ELF64：.text / .symtab / .strtab / .shstrtab。
/// .symtab 里刻意放一条 STT_FUNC 已定义、一条 N_UNDEF、一条 STT_FUNC 已定义，
/// 用来验证「只留落在 .text 内的已定义函数」这条过滤。
Uint8List buildElf64Arm64() {
  const textOff = 0x100;
  const textAddr = 0x1000;
  const symOff = 0x110;
  const strOff = 0x180;
  const shStrOff = 0x1C0;
  const shOff = 0x200;
  const shNum = 5;

  final text = <int>[
    0x20, 0x00, 0x40, 0x39, // ldrb w0, [x1]
    0xC0, 0x03, 0x5F, 0xD6, // ret
    0x1F, 0x20, 0x03, 0xD5, // nop
    0xC0, 0x03, 0x5F, 0xD6, // ret
  ];

  final strtab = <int>[...utf8.encode('\u0000func_a\u0000undef_b\u0000func_b\u0000')];
  final shstrtab = <int>[...utf8.encode('\u0000.text\u0000.symtab\u0000.strtab\u0000.shstrtab\u0000')];

  final out = <int>[];
  // ELF header
  out
    ..addAll([0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    ..addAll(_le16(2)) // e_type = EXEC
    ..addAll(_le16(183)) // e_machine = AArch64
    ..addAll(_le32(1)) // e_version
    ..addAll(_le64(textAddr)) // e_entry
    ..addAll(_le64(0)) // e_phoff
    ..addAll(_le64(shOff)) // e_shoff
    ..addAll(_le32(0)) // e_flags
    ..addAll(_le16(64)) // e_ehsize
    ..addAll(_le16(56)) // e_phentsize
    ..addAll(_le16(0)) // e_phnum
    ..addAll(_le16(64)) // e_shentsize
    ..addAll(_le16(shNum)) // e_shnum
    ..addAll(_le16(4)); // e_shstrndx

  void padTo(int target) {
    while (out.length < target) {
      out.add(0);
    }
  }

  padTo(textOff);
  out.addAll(text);
  padTo(symOff);

  // nlist_64：st_name(4) st_info(1) st_other(1) st_shndx(2) st_value(8) st_size(8)
  void sym(int nameOff, int info, int shndx, int value) {
    out
      ..addAll(_le32(nameOff))
      ..addAll([info, 0])
      ..addAll(_le16(shndx))
      ..addAll(_le64(value))
      ..addAll(_le64(8));
  }

  sym(0, 0, 0, 0); // 空符号
  sym(1, 0x12, 1, textAddr); // func_a：GLOBAL|FUNC，已定义
  sym(8, 0x12, 0, 0); // undef_b：N_UNDEF，地址 0，必须被过滤
  sym(16, 0x12, 1, textAddr + 8); // func_b：已定义

  padTo(strOff);
  out.addAll(strtab);
  padTo(shStrOff);
  out.addAll(shstrtab);
  padTo(shOff);

  void shdr(int name, int type, int flags, int addr, int off, int size, int link, int info,
      int align, int entsize) {
    out
      ..addAll(_le32(name))
      ..addAll(_le32(type))
      ..addAll(_le64(flags))
      ..addAll(_le64(addr))
      ..addAll(_le64(off))
      ..addAll(_le64(size))
      ..addAll(_le32(link))
      ..addAll(_le32(info))
      ..addAll(_le64(align))
      ..addAll(_le64(entsize));
  }

  shdr(0, 0, 0, 0, 0, 0, 0, 0, 0, 0); // 0 null
  shdr(1, 1, 6, textAddr, textOff, text.length, 0, 0, 4, 0); // 1 .text
  shdr(7, 2, 0, 0, symOff, 4 * 24, 3, 1, 8, 24); // 2 .symtab（link=3 → .strtab）
  shdr(15, 3, 0, 0, strOff, strtab.length, 0, 0, 1, 0); // 3 .strtab
  shdr(23, 3, 0, 0, shStrOff, shstrtab.length, 0, 0, 1, 0); // 4 .shstrtab

  return Uint8List.fromList(out);
}

// ---------------------------------------------------------------- Mach-O FAT

/// 造一个 FAT 通用二进制，只有一个 arm64 slice，且 slice 放在文件 0x1000 处。
/// slice 内所有 offset（__text 的 0x100、LC_SYMTAB 的 symoff/stroff）都是**相对 slice 起点**，
/// 所以「有没有把 base 加上」这件事能被这个夹具直接抓出来。
Uint8List buildFatMacho() {
  const sliceBase = 0x1000;
  const sliceSize = 0x1000;
  const textOff = 0x100;
  const symOff = 0x140;
  const strOff = 0x180;

  final slice = <int>[];
  void padTo(int target) {
    while (slice.length < target) {
      slice.add(0);
    }
  }

  // mach_header_64
  slice
    ..addAll(_le32(0xFEEDFACF))
    ..addAll(_le32(0x0100000C)) // CPU_TYPE_ARM64
    ..addAll(_le32(0))
    ..addAll(_le32(2)) // MH_EXECUTE
    ..addAll(_le32(2)) // ncmds
    ..addAll(_le32(152 + 24)) // sizeofcmds
    ..addAll(_le32(0))
    ..addAll(_le32(0));

  // LC_SEGMENT_64 __TEXT（段头 72 + 一节 80）
  slice
    ..addAll(_le32(0x19))
    ..addAll(_le32(152))
    ..addAll(utf8.encode('__TEXT'))
    ..addAll(List<int>.filled(10, 0))
    ..addAll(_le64(0x100000000)) // vmaddr
    ..addAll(_le64(0x4000)) // vmsize
    ..addAll(_le64(0)) // fileoff
    ..addAll(_le64(0x4000)) // filesize
    ..addAll(_le32(5))
    ..addAll(_le32(5))
    ..addAll(_le32(1)) // nsects
    ..addAll(_le32(0));
  // section_64 __text
  slice
    ..addAll(utf8.encode('__text'))
    ..addAll(List<int>.filled(10, 0))
    ..addAll(utf8.encode('__TEXT'))
    ..addAll(List<int>.filled(10, 0))
    ..addAll(_le64(0x100001000)) // addr
    ..addAll(_le64(16)) // size
    ..addAll(_le32(textOff)) // offset（slice 相对）
    ..addAll(_le32(2))
    ..addAll(_le32(0))
    ..addAll(_le32(0))
    ..addAll(_le32(0x80000400))
    ..addAll(_le32(0))
    ..addAll(_le32(0))
    ..addAll(_le32(0));

  // LC_SYMTAB
  slice
    ..addAll(_le32(0x2))
    ..addAll(_le32(24))
    ..addAll(_le32(symOff)) // symoff（slice 相对）
    ..addAll(_le32(2)) // nsyms
    ..addAll(_le32(strOff)) // stroff（slice 相对）
    ..addAll(_le32(0x20)); // strsize

  padTo(textOff);
  slice.addAll(<int>[
    0x20, 0x00, 0x40, 0x39, // ldrb w0, [x1]
    0xC0, 0x03, 0x5F, 0xD6, // ret
    0x1F, 0x20, 0x03, 0xD5, // nop
    0xC0, 0x03, 0x5F, 0xD6, // ret
  ]);

  padTo(symOff);
  // nlist_64：N_SECT（0x0F = N_SECT|N_EXT）带真实地址；N_UNDF（0x01）地址 0 必须被过滤
  slice
    ..addAll(_le32(1))
    ..addAll([0x0F, 1])
    ..addAll(_le16(0))
    ..addAll(_le64(0x100001000));
  slice
    ..addAll(_le32(7))
    ..addAll([0x01, 0])
    ..addAll(_le16(0))
    ..addAll(_le64(0));

  padTo(strOff);
  slice.addAll(utf8.encode('\u0000_main\u0000_printf\u0000'));

  padTo(sliceSize);

  final out = <int>[];
  out
    ..addAll(_be32(0xCAFEBABE))
    ..addAll(_be32(1)) // nfat_arch
    ..addAll(_be32(0x0100000C)) // cputype
    ..addAll(_be32(0)) // cpusubtype
    ..addAll(_be32(sliceBase)) // offset
    ..addAll(_be32(sliceSize)) // size
    ..addAll(_be32(12)); // align
  while (out.length < sliceBase) {
    out.add(0);
  }
  out.addAll(slice);
  return Uint8List.fromList(out);
}

// ---------------------------------------------------------------- AXML

/// 造一个最小 AndroidManifest.xml（二进制 AXML），含 package="com.test.app"。
/// 字符串池用 UTF-16（flags=0），字符串偏移数组起点按 headerSize(0x1C) 计算。
Uint8List buildAxml() {
  const strings = ['manifest', 'package', 'com.test.app'];

  // 字符串池数据区：每条 = u16 字符数 + UTF-16LE + 0x0000
  final poolData = <int>[];
  final offsets = <int>[];
  for (final s in strings) {
    offsets.add(poolData.length);
    poolData.addAll(_le16(s.length));
    for (final c in s.codeUnits) {
      poolData.addAll(_le16(c));
    }
    poolData.addAll(_le16(0));
  }

  const poolHeaderSize = 0x1C;
  final stringsStart = poolHeaderSize + strings.length * 4;
  final poolSize = stringsStart + poolData.length;

  final pool = <int>[];
  pool
    ..addAll(_le16(0x0001)) // RES_STRING_POOL_TYPE
    ..addAll(_le16(poolHeaderSize))
    ..addAll(_le32(poolSize))
    ..addAll(_le32(strings.length)) // stringCount
    ..addAll(_le32(0)) // styleCount
    ..addAll(_le32(0)) // flags：0 = UTF-16
    ..addAll(_le32(stringsStart))
    ..addAll(_le32(0)); // stylesStart
  for (final o in offsets) {
    pool.addAll(_le32(o));
  }
  pool.addAll(poolData);

  // START_TAG：header 16 + ext 20 + 1 个属性 20
  const attrCount = 1;
  const tagSize = 16 + 20 + attrCount * 20;
  final tag = <int>[];
  tag
    ..addAll(_le16(0x0102)) // RES_XML_START_ELEMENT_TYPE
    ..addAll(_le16(16))
    ..addAll(_le32(tagSize))
    ..addAll(_le32(1)) // lineNumber
    ..addAll(_le32(0xFFFFFFFF)) // comment
    ..addAll(_le32(0xFFFFFFFF)) // ns
    ..addAll(_le32(0)) // name = "manifest"
    ..addAll(_le16(20)) // attributeStart
    ..addAll(_le16(20)) // attributeSize
    ..addAll(_le16(attrCount))
    ..addAll(_le16(0)) // idIndex
    ..addAll(_le16(0)) // classIndex
    ..addAll(_le16(0)); // styleIndex
  // attribute：ns / name / rawValue / typedValue(size,res0,dataType,data)
  tag
    ..addAll(_le32(0xFFFFFFFF))
    ..addAll(_le32(1)) // name = "package"
    ..addAll(_le32(0xFFFFFFFF)) // rawValue
    ..addAll(_le16(8)) // size
    ..addAll([0, 0x03]) // res0, dataType=TYPE_STRING
    ..addAll(_le32(2)); // data = "com.test.app"

  final total = 8 + pool.length + tag.length;
  final out = <int>[];
  out
    ..addAll(_le16(0x0003)) // RES_XML_TYPE
    ..addAll(_le16(8))
    ..addAll(_le32(total))
    ..addAll(pool)
    ..addAll(tag);
  return Uint8List.fromList(out);
}
