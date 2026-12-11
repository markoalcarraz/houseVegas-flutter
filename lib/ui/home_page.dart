import 'dart:async';

import 'package:flutter/material.dart';

import '../domain/labels.dart';
import '../notifications.dart';
import '../session.dart';
import 'collections_page.dart';
import 'floors_page.dart';
import 'occupants_page.dart';
import 'settings_page.dart';
import 'sync_page.dart';
import 'tickets_page.dart';
import 'users_page.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  StreamSubscription<void>? _reminders;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final db = Session.of(context).db;
      Notifier.loggedIn = true;
      _reminders = Notifier.watch(db);
      Notifier.reschedule(db);
      Notifier.consumePending(); // app opened from a notification
    });
  }

  @override
  void dispose() {
    _reminders?.cancel();
    Notifier.loggedIn = false;
    super.dispose();
  }

  static const _titles = ['Pisos', 'Cobranza', 'Incidencias', 'Más'];

  @override
  Widget build(BuildContext context) {
    final session = Session.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('House Vegas · ${_titles[_tab]}'),
        actions: const [SyncButton()],
      ),
      body: switch (_tab) {
        0 => const FloorsView(),
        1 => const CollectionsView(),
        2 => const TicketsView(),
        _ => ListView(children: [
            ListTile(
              leading: const Icon(Icons.person),
              title: Text(session.username ?? ''),
              subtitle: Text(userRoleLabel[session.role] ?? ''),
            ),
            const Divider(),
            _link(context, Icons.people, 'Ocupantes', const OccupantsPage()),
            _link(context, Icons.sync, 'Sincronización', const SyncPage()),
            if (session.isAdmin) _link(context, Icons.manage_accounts, 'Usuarios', const UsersPage()),
            _link(context, Icons.settings, 'Ajustes', const SettingsPage()),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Cerrar sesión'),
              onTap: () => _logout(context, session),
            ),
          ]),
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.apartment), label: 'Pisos'),
          NavigationDestination(icon: Icon(Icons.payments), label: 'Cobranza'),
          NavigationDestination(icon: Icon(Icons.build), label: 'Incidencias'),
          NavigationDestination(icon: Icon(Icons.menu), label: 'Más'),
        ],
      ),
    );
  }

  Widget _link(BuildContext context, IconData icon, String title, Widget page) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
      );

  Future<void> _logout(BuildContext context, Session session) async {
    final pending = await session.db.watchPendingCount().first;
    if (!context.mounted) return;
    final ok = await confirm(
      context,
      '¿Cerrar sesión?',
      body: pending > 0
          ? 'Hay $pending cambios sin sincronizar. Se conservan en el equipo y se enviarán al volver a iniciar sesión.'
          : null,
      ok: 'Cerrar sesión',
    );
    if (!ok) return;
    await Notifier.cancelAll();
    await session.logout();
  }
}

/// AppBar action: pending count badge; opens the Sincronizar panel.
class SyncButton extends StatelessWidget {
  const SyncButton({super.key});

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    return StreamBuilder<int>(
      stream: db.watchPendingCount(),
      builder: (context, s) {
        final n = s.data ?? 0;
        return IconButton(
          tooltip: 'Sincronizar ($n pendientes)',
          icon: Badge(
            isLabelVisible: n > 0,
            label: Text('$n'),
            child: const Icon(Icons.sync),
          ),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncPage())),
        );
      },
    );
  }
}
