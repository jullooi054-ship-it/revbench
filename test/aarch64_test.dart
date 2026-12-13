import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:revbench/models.dart';
import 'package:revbench/services/aarch64.dart';

/// 把一串 32 位指令字按小端排成代码段。
Uint8List code(List<int> words) {
  final b = ByteData(words.length * 4);
  for (var i = 0; i < words.length; i++) {
    b.setUint32(i * 4, words[i], Endian.little);
  }
  return b.buffer.asUint8List();
}

String one(int w) => disasmAArch64(code([w]), 0x1000).first.text;

void main() {
  group('Load/Store unsigned immediate：size 决定助记符', () {
    test('size=0 出 strb / ldrb，不再被吃成 str / ldr', () {
      expect(one(0x39400020), 'ldrb w0, [x1]'); // ldrb w0,[x1]
      expect(one(0x39000462), 'strb w2, [x3, #1]'); // strb w2,[x3,#1]
    });

    test('size=1 出 strh / ldrh', () {
      expect(one(0x794000C5), 'ldrh w5, [x6]'); // ldrh w5,[x6]
      expect(one(0x79000862), 'strh w2, [x3, #4]'); // strh w2,[x3,#4]
    });

    test('size=2 出 ldr / str w 形式', () {
      expect(one(0xB9400420), 'ldr w0, [x1, #4]'); // ldr w0,[x1,#4]
      expect(one(0xB9000420), 'str w0, [x1, #4]'); // str w0,[x1,#4]
    });

    test('size=3 出 ldr / str x 形式', () {
      expect(one(0xF9400420), 'ldr x0, [x1, #8]'); // ldr x0,[x1,#8]
      expect(one(0xF9000420), 'str x0, [x1, #8]'); // str x0,[x1,#8]
    });

    test('opc=2 有符号加载：目标寄存器是 x', () {
      expect(one(0x39800907), 'ldrsb x7, [x8, #2]'); // ldrsb x7,[x8,#2]
      expect(one(0x79800507), 'ldrsh x7, [x8, #2]'); // ldrsh x7,[x8,#2]（imm12=1，偏移 1<<1）
      expect(one(0xB9800420), 'ldrsw x0, [x1, #4]'); // ldrsw x0,[x1,#4]
    });

    test('opc=3：size=2/3 是 prfm，size=0/1 是有符号加载到 w', () {
      expect(one(0xF9800020), 'prfm [x1]'); // prfm [x1]（size=3,opc=2）
      expect(one(0xB9C00020), 'prfm [x1]'); // prfm [x1]（size=2,opc=3）
      expect(one(0x39C00007), 'ldrsb w7, [x0]'); // ldrsb w7,[x0]（size=0,opc=3）
    });
  });

  group('logical shifted register：N 位决定 and/bic 一族', () {
    test('N=0 出 and/orr/eor/ands', () {
      expect(one(0x0A020020), 'and w0, w1, w2');
      expect(one(0x2A020020), 'orr w0, w1, w2');
      expect(one(0x4A020020), 'eor w0, w1, w2');
      expect(one(0x6A020020), 'ands w0, w1, w2');
    });

    test('N=1 出 bic/orn/eon/bics，不再把 bic 解成 and', () {
      // N=bit21，Rm 在 bit20-16，imm6 在 bit15-10
      expect(one(0x0A220020), 'bic w0, w1, w2');
      expect(one(0x2A220020), 'orn w0, w1, w2');
      expect(one(0x4A220020), 'eon w0, w1, w2');
      expect(one(0x6A220020), 'bics w0, w1, w2');
    });

    test('rn=31 的 orr/orn 分别折叠成 mov / mvn', () {
      expect(one(0x2A0203E0), 'mov w0, w2');
      expect(one(0x2A2203E0), 'mvn w0, w2');
    });
  });

  group('LDP/STP', () {
    test('stp x29,x30,[sp,#-16]! 的 pre-index 与 sp 基址', () {
      expect(one(0xA9BF7BFD), 'stp x29, x30, [sp, #-16]!');
    });

    test('ldp x29,x30,[sp],#16 的 post-index', () {
      expect(one(0xA8C17BFD), 'ldp x29, x30, [sp], #16');
    });

    test('32 位 ldp 用 w 寄存器', () {
      // ldp w0, w1, [x2]  → opc=0, L=1, mode=0
      expect(one(0x28400440), 'ldp w0, w1, [x2]');
    });
  });

  group('基础指令', () {
    test('nop / ret / ret x19 / br', () {
      expect(one(0xD503201F), 'nop');
      expect(one(0xD65F03C0), 'ret');
      expect(one(0xD65F0260), 'ret x19');
      expect(one(0xD61F0220), 'br x17');
    });

    test('b / bl 的目标地址按 PC 相对计算', () {
      final ins = disasmAArch64(code([0x14000002, 0x94000000]), 0x1000);
      expect(ins[0].text, 'b 0x0000000000001008');
      expect(ins[1].text, 'bl 0x0000000000001004');
    });

    test('cbz / b.cond', () {
      expect(one(0xB4000040), 'cbz x0, 0x0000000000001008');
      expect(one(0x54000040), 'b.eq 0x0000000000001008');
    });
  });

  group('CFG', () {
    test('无条件跳转没有 fallthrough，条件跳转有两条后继', () {
      // 0x1000: cbz x0, 0x100C
      // 0x1004: b 0x100C
      // 0x1008: nop
      // 0x100C: ret
      final ins = disasmAArch64(
        code([0xB4000060, 0x14000002, 0xD503201F, 0xD65F03C0]),
        0x1000,
      );
      final cfg = buildCfg(ins);
      expect(cfg.length, 4);
      // 第一块（cbz）后继：跳转目标 0x100C + 顺序落入 0x1004
      expect(cfg[0].start, 0x1000);
      expect(cfg[0].succ.toSet(), {0x1004, 0x100C});
      // 第二块以无条件 b 结尾，只有跳转目标
      expect(cfg[1].start, 0x1004);
      expect(cfg[1].succ, [0x100C]);
      // 第三块 nop 顺序落入 0x100C
      expect(cfg[2].start, 0x1008);
      expect(cfg[2].succ, [0x100C]);
      // 最后一块以 ret 结尾，无后继
      expect(cfg[3].succ, isEmpty);
    });
  });

  test('畸形指令不抛异常，回落 .word', () {
    final ins = disasmAArch64(code([0x00000000, 0xFFFFFFFF]), 0);
    expect(ins.length, 2);
    expect(ins[0].text, startsWith('.word'));
  });

  test('AsmInsn 的字节序显示为小端', () {
    final i = AsmInsn(0x1000, 0x39400020, 'x');
    expect(i.bytesHex, '20 00 40 39');
    expect(i.addrHex, '0x0000001000');
  });
}
