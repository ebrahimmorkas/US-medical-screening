import 'package:flutter/material.dart';

import 'data/repository.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repo = await Repository.create();
  runApp(MedicalScreeningApp(repo: repo));
}

class MedicalScreeningApp extends StatelessWidget {
  const MedicalScreeningApp({super.key, required this.repo});

  final Repository repo;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Medical Screening',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0F766E), useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF0F766E), brightness: Brightness.dark, useMaterial3: true),
      home: HomeScreen(repo: repo),
    );
  }
}
