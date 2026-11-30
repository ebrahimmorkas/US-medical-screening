import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

import 'data/repository.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // In the browser, SQLite runs as WebAssembly (web/sqlite3.wasm + web/sqflite_sw.js)
  if (kIsWeb) databaseFactory = databaseFactoryFfiWeb;
  final repo = await Repository.create();
  runApp(MedicalScreeningApp(repo: repo));
}

class MedicalScreeningApp extends StatelessWidget {
  MedicalScreeningApp({super.key, required this.repo});

  final Repository repo;
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: repo.session,
      builder: (context, _) {
        final session = repo.session;
        return MaterialApp(
          title: 'Medical Screening',
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigator,
          theme: ThemeData(colorSchemeSeed: const Color(0xFF0F766E), useMaterial3: true),
          darkTheme:
              ThemeData(colorSchemeSeed: const Color(0xFF0F766E), brightness: Brightness.dark, useMaterial3: true),
          // Not signed in on this device: sign-in screen. Signed in: the app (also offline).
          home: session.signedIn
              ? HomeScreen(key: ValueKey(session.user!.username), repo: repo)
              : LoginScreen(key: const ValueKey('login'), repo: repo),
          // Sign-in expired while signed in: a banner on every screen, so scanning is not interrupted
          builder: (context, child) => session.signedIn && session.expired
              ? _SignInAgainBanner(
                  onSignIn: () => _navigator.currentState?.push(MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) => LoginScreen(repo: repo, again: true),
                  )),
                  child: child!,
                )
              : child!,
        );
      },
    );
  }
}

class _SignInAgainBanner extends StatelessWidget {
  const _SignInAgainBanner({required this.onSignIn, required this.child});

  final VoidCallback onSignIn;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Material(
          color: scheme.errorContainer,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  Icon(Icons.lock_clock, color: scheme.onErrorContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Signed out by the server. Keep scanning; saves wait on this phone until you sign in.',
                      style: TextStyle(color: scheme.onErrorContainer),
                    ),
                  ),
                  TextButton(onPressed: onSignIn, child: const Text('Sign in')),
                ],
              ),
            ),
          ),
        ),
        // The banner already covers the status bar, so the screens below don't need to
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
      ],
    );
  }
}
