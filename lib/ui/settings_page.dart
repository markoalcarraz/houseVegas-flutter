import 'package:flutter/material.dart';

import '../data/local/maintenance_ops.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../domain/money.dart';
import '../notifications.dart';
import '../session.dart';
import 'widgets.dart';

/// Utility tariffs (used to price meter readings) + device info.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _form = GlobalKey<FormState>();
  final _tariffs = {for (final m in MeterType.values) m: TextEditingController()};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final db = Session.of(context).db;
    for (final m in MeterType.values) {
      db.tariffCents(m).then((c) => _tariffs[m]!.text = moneyController(c).text);
    }
  }

  @override
  void dispose() {
    for (final c in _tariffs.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = Session.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const SectionTitle('Tarifas de servicios (por unidad)'),
            for (final m in MeterType.values) MoneyField(controller: _tariffs[m]!, label: meterTypeLabel[m]!),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () async {
                if (!_form.currentState!.validate()) return;
                await guarded(context, () async {
                  for (final m in MeterType.values) {
                    await session.db.setTariffCents(m, parseSoles(_tariffs[m]!.text));
                  }
                }, success: 'Tarifas guardadas');
              },
              child: const Text('Guardar tarifas'),
            ),
            if (Notifier.supported) ...[
              const SectionTitle('Notificaciones'),
              StreamBuilder<String?>(
                stream: session.db.watchMeta('notify_enabled'),
                builder: (_, s) => SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Avisar vencimientos'),
                  subtitle: const Text('Alquileres, cuotas, pagos vencidos y fin de estadías'),
                  value: s.data != 'false',
                  onChanged: (v) => session.db.setMeta('notify_enabled', '$v'),
                ),
              ),
              StreamBuilder<String?>(
                stream: session.db.watchMeta('notify_days_before'),
                builder: (_, s) => DropdownButtonFormField<int>(
                  initialValue: int.tryParse(s.data ?? '') ?? 3,
                  decoration: const InputDecoration(labelText: 'Avisar con anticipación'),
                  items: [
                    for (final d in [0, 1, 2, 3, 5, 7])
                      DropdownMenuItem(value: d, child: Text(d == 0 ? 'Solo el mismo día' : '$d días antes')),
                  ],
                  onChanged: (v) => session.db.setMeta('notify_days_before', '$v'),
                ),
              ),
            ],
            const SectionTitle('Equipo'),
            ListTile(contentPadding: EdgeInsets.zero, title: const Text('Servidor'), subtitle: Text(session.serverUrl)),
            ListTile(contentPadding: EdgeInsets.zero, title: const Text('ID de dispositivo'), subtitle: Text(session.deviceId)),
          ],
        ),
      ),
    );
  }
}
