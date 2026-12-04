import 'package:flutter/material.dart';

import 'core.dart';
import 'home_screen.dart';
import 'login_screen.dart';
import 'printer.dart';
import 'push.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.loadToken();
  await PrinterService.instance.load();

  // Notifications (Firebase)
  await Push.init();
  if (Api.token != null) Push.register();

  // Session expired -> back to login
  Api.onUnauthorized = () {
    navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (r) => false,
    );
  };

  runApp(const ShopApp());
}

class ShopApp extends StatelessWidget {
  const ShopApp({super.key});

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF16A34A);
    return MaterialApp(
      title: 'THG Shop',
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: messengerKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: green, primary: green),
        scaffoldBackgroundColor: const Color(0xFFF3F5F4),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF14532D),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: Api.token == null ? const LoginScreen() : const HomeScreen(),
    );
  }
}
