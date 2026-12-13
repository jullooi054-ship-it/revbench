import 'package:flutter/material.dart';

class AppColors {
  static const bg1 = Color(0xFF0B0F14);
  static const bg2 = Color(0xFF121821);
  static const card = Color.fromARGB(15, 255, 255, 255); // rgba(255,255,255,.06)
  static const cardBorder = Color.fromARGB(26, 255, 255, 255); // .10
  static const accent = Color(0xFF2DD4BF); // 青绿 主色
  static const accent2 = Color(0xFF22D3EE); // 强调
  static const h1 = Color(0xFFF5F7FF);
  static const body = Color(0xFFC9D1E6);
  static const sub = Color(0xFF8B93A7);
  static const selBg = Color(0x292DD4BF); // rgba(45,212,191,.16)
  static const onAccent = Color(0xFF05131A);
}

ThemeData buildTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  // 界面所有文字样式都在 workbench_screen 里就地写死（跟 UI 定稿一一对应），
  // 这里不再覆盖 textTheme / snackBarTheme，免得留一堆不生效的死配置。
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.bg1,
    colorScheme: ColorScheme.fromSeed(seedColor: AppColors.accent, brightness: Brightness.dark),
  );
}
