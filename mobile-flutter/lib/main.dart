import 'package:flutter/material.dart';
import 'screens/hosts_screen.dart';

void main() {
  runApp(const RemoteCodexApp());
}

class RemoteCodexApp extends StatelessWidget {
  const RemoteCodexApp({super.key});

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0C0F0B);
    const surface = Color(0xFF151914);
    const accent = Color(0xFFC9F56F);

    return MaterialApp(
      title: 'Remote Codex',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          onPrimary: Color(0xFF17200D),
          surface: surface,
          onSurface: Color(0xFFF2F7EE),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: bg,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        cardTheme: CardTheme(
          color: surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0x1FEBF4E5)),
          ),
        ),
        useMaterial3: true,
      ),
      home: const HostsScreen(),
    );
  }
}
