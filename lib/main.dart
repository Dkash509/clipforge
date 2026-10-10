import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'widgets/brand.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const ClipForgeApp());
}

class ClipForgeApp extends StatelessWidget {
  const ClipForgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: brandPink,
      brightness: Brightness.dark,
    ).copyWith(primary: brandPink, secondary: brandPurple, surface: const Color(0xFF111117));
    return MaterialApp(
      title: 'ClipForge',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFF0B0B10),
        cardTheme: const CardThemeData(color: surfaceColor),
        chipTheme: ChipThemeData(
          backgroundColor: surfaceColor,
          selectedColor: brandPink.withValues(alpha: 0.25),
          side: BorderSide.none,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
        sliderTheme: const SliderThemeData(
          activeTrackColor: brandPink,
          thumbColor: Colors.white,
          inactiveTrackColor: Colors.white24,
          trackHeight: 3,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
