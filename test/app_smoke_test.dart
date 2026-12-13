import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:revbench/main.dart';

/// 冒烟测试：应用能起来，关键区域渲染出来，没有溢出/异常。
void main() {
  testWidgets('启动后顶栏、导入按钮、状态条都在', (tester) async {
    await tester.pumpWidget(const RevBenchApp());
    await tester.pumpAndSettle();

    expect(find.text('逆向工作台'), findsOneWidget);
    expect(find.text('导入'), findsOneWidget);
    expect(find.text('搜索函数 / 符号 / 地址…'), findsOneWidget);
    expect(find.textContaining('就绪'), findsWidgets);
    // 没选样本时不该出现标签栏
    expect(find.text('反汇编'), findsNothing);
  });

  testWidgets('侧栏抽屉能打开并显示内存快照标题', (tester) async {
    await tester.pumpWidget(const RevBenchApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.developer_board));
    await tester.pumpAndSettle();

    expect(find.text('内存 / 寄存器'), findsOneWidget);
  });
}
