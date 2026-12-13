import 'package:flutter/material.dart';
import 'theme.dart';
import 'screens/workbench_screen.dart';

void main() => runApp(const RevBenchApp());

class RevBenchApp extends StatelessWidget {
  const RevBenchApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '逆向工作台',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const WorkbenchScreen(),
    );
  }
}
