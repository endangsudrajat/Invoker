import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'providers/finance_provider.dart';
import 'services/session_store.dart';
import 'theme/app_theme.dart';
import 'screens/home_shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Desktop FFI support for Linux/Windows/macOS
  if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // Set system navigation & status bar styles
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  // Prevent any RenderFlex overflow banner from rendering on UI
  ErrorWidget.builder = (FlutterErrorDetails details) {
    final isOverflow = details.exceptionAsString().contains('overflowed by');
    if (isOverflow) {
      return const SizedBox.shrink();
    }
    return ErrorWidget(details.exception);
  };

  final financeProvider = FinanceProvider();
  await financeProvider.initialize();

  // Kalau sebelumnya sudah login SPX, pakai nama akun SPX sebagai nama user.
  final savedSession = await SessionStore().load();
  if (savedSession != null && savedSession.looksLoggedIn) {
    financeProvider.setSpxAccountName(savedSession.prettyDisplayName);
  }

  runApp(LastMileApp(provider: financeProvider));
}

class LastMileApp extends StatelessWidget {
  final FinanceProvider provider;

  const LastMileApp({super.key, required this.provider});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: provider,
      builder: (context, _) {
        return MaterialApp(
          title: 'Last Mile',
          debugShowCheckedModeBanner: false,
          themeMode: provider.isDarkMode ? ThemeMode.dark : ThemeMode.light,
          theme: AppTheme.lightTheme(),
          darkTheme: AppTheme.darkTheme(),
          home: HomeShell(provider: provider),
        );
      },
    );
  }
}
