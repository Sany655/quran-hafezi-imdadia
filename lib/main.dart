import 'package:flutter/material.dart';
import 'screens/quran_pages_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const QuranPagesApp());
}

class QuranPagesApp extends StatelessWidget {
  const QuranPagesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'আল-কুরআন — শুধু মুশাফ',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0F5132), // Emerald Islamic Green
          primary: const Color(0xFF0F5132),
          secondary: const Color(0xFFD4AF37), // Islamic Gold
        ),
        scaffoldBackgroundColor: const Color(0xFFFBF8EE),
      ),
      home: const QuranPagesScreen(),
    );
  }
}
