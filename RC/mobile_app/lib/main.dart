import 'package:flutter/material.dart';

import 'screens/connection_screen.dart';

void main() {
  runApp(const AtlasCarRemoteApp());
}

class AtlasCarRemoteApp extends StatelessWidget {
  const AtlasCarRemoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Atlas Car Remote',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1565C0),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF6F8FB),
        useMaterial3: true,
      ),
      home: const ConnectionScreen(),
    );
  }
}
