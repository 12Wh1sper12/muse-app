/// NarrativeText Debug 验证独立入口（P0-b）。
///
/// 仅用于视觉验收：`flutter run/build -t lib/main_narrative_lab.dart`。
/// 不注册路由、不接入正式 main.dart；P0-c/正式聊天页实现后本文件随验收基线归档。
library;

import 'package:flutter/material.dart';

import 'package:muse_app/ui/narrative/narrative_lab_page.dart';

void main() {
  runApp(const _NarrativeLabApp());
}

class _NarrativeLabApp extends StatelessWidget {
  const _NarrativeLabApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'muse NarrativeText Lab (P0-b)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),
      home: const NarrativeLabPage(),
    );
  }
}
