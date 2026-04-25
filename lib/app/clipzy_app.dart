import 'package:flutter/material.dart';

import '../state/clipzy_controller.dart';
import '../theme/clipzy_theme.dart';
import '../ui/home/home_screen.dart';

class ClipzyApp extends StatefulWidget {
  const ClipzyApp({super.key});

  @override
  State<ClipzyApp> createState() => _ClipzyAppState();
}

class _ClipzyAppState extends State<ClipzyApp> {
  late final ClipzyController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ClipzyController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Clipzy',
      debugShowCheckedModeBanner: false,
      theme: buildClipzyTheme(brightness: Brightness.dark),
      darkTheme: buildClipzyTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.dark,
      home: ClipzyHomeScreen(controller: _controller),
    );
  }
}
