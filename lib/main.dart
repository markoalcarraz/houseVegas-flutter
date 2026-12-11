import 'package:flutter/material.dart';

import 'data/local/db.dart';
import 'notifications.dart';
import 'session.dart';
import 'ui/home_page.dart';
import 'ui/login_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final session = Session(AppDb());
  await session.load();
  await Notifier.init();
  runApp(SessionScope(session: session, child: const HouseVegasApp()));
}

class HouseVegasApp extends StatelessWidget {
  const HouseVegasApp({super.key});

  @override
  Widget build(BuildContext context) {
    final session = Session.of(context);
    return MaterialApp(
      title: 'House Vegas',
      navigatorKey: Notifier.navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF6A1B9A), useMaterial3: true),
      // Key forces a fresh navigator on login/logout.
      home: session.loggedIn ? HomePage(key: ValueKey(session.username)) : const LoginPage(),
    );
  }
}
