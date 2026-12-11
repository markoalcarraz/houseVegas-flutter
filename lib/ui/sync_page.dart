import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';

import '../data/local/db.dart';
import '../data/remote/api.dart';
import '../domain/labels.dart';
import '../session.dart';
import '../sync/sync_service.dart';
import 'widgets.dart';

/// "Sincronizar" panel: pending count, last sync, progress, conflicts and errors.
class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  bool _running = false;
  String? _step;
  double? _fraction;
  String? _result;

  Future<void> _sync() async {
    final session = Session.of(context);
    setState(() {
      _running = true;
      _result = null;
    });
    try {
      final report = await SyncService(session.db, session.api, session.deviceId).run(
        onProgress: (step, fraction) => setState(() {
          _step = step;
          _fraction = fraction;
        }),
      );
      _result = report.toString();
    } on ApiException catch (e) {
      _result = e.message;
      if (e.unauthorized && mounted) {
        await session.logout(); // pending changes stay in the outbox
        return;
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = Session.of(context);
    final db = session.db;
    return Scaffold(
      appBar: AppBar(title: const Text('Sincronización')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          StreamBuilder<int>(
            stream: db.watchPendingCount(),
            builder: (_, s) => ListTile(
              leading: const Icon(Icons.cloud_upload_outlined),
              title: const Text('Cambios pendientes'),
              trailing: Text('${s.data ?? 0}', style: Theme.of(context).textTheme.titleLarge),
            ),
          ),
          StreamBuilder<String?>(
            stream: db.watchMeta('last_sync_at'),
            builder: (_, s) => ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Última sincronización'),
              trailing: Text(s.data == null ? 'Nunca' : formatDateTime(DateTime.parse(s.data!))),
            ),
          ),
          ListTile(leading: const Icon(Icons.dns), title: const Text('Servidor'), subtitle: Text(session.serverUrl)),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _running ? null : _sync,
            icon: const Icon(Icons.sync),
            label: const Text('Sincronizar'),
          ),
          if (_running) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _fraction),
            if (_step != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_step!)),
          ],
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_result!, style: Theme.of(context).textTheme.titleSmall),
            ),
          const SectionTitle('Conflictos y errores'),
          StreamBuilder<List<SyncQueueData>>(
            stream: (db.select(db.syncQueue)
                  ..where((q) => q.lastError.isNotNull())
                  ..orderBy([(q) => OrderingTerm(expression: q.seq)]))
                .watch(),
            builder: (context, s) {
              final list = s.data ?? [];
              if (list.isEmpty) return const Text('Sin problemas');
              return Column(children: [for (final q in list) _FailedItem(q: q)]);
            },
          ),
        ],
      ),
    );
  }
}

class _FailedItem extends StatelessWidget {
  const _FailedItem({required this.q});
  final SyncQueueData q;

  static const _entityLabel = {
    'rooms': 'Habitación',
    'occupants': 'Ocupante',
    'contracts': 'Contrato',
    'charges': 'Cargo',
    'payments': 'Pago',
    'meter_readings': 'Lectura',
    'maintenance_tickets': 'Incidencia',
  };

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    final isConflict = q.conflictJson != null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${isConflict ? 'Conflicto' : 'Rechazado'} · ${_entityLabel[q.entity] ?? q.entity}',
              style: Theme.of(context).textTheme.titleSmall),
          Text(q.lastError ?? ''),
          Text('Intentos: ${q.attemptCount}', style: Theme.of(context).textTheme.bodySmall),
          Wrap(spacing: 8, children: [
            if (isConflict) ...[
              TextButton(
                onPressed: () => guarded(context, () => keepMyVersion(db, q), success: 'Se enviará tu versión'),
                child: const Text('Usar la mía'),
              ),
              TextButton(
                onPressed: () => guarded(context, () => useServerVersion(db, q), success: 'Se aplicó la del servidor'),
                child: const Text('Usar la del servidor'),
              ),
            ] else
              TextButton(
                onPressed: () async {
                  if (await confirm(context, '¿Descartar este cambio?',
                          body: 'Se perderá en este equipo. Puedes corregir el dato y volver a sincronizar en su lugar.',
                          ok: 'Descartar') &&
                      context.mounted) {
                    await guarded(context, () => discardChange(db, q));
                  }
                },
                child: const Text('Descartar'),
              ),
          ]),
        ]),
      ),
    );
  }
}
