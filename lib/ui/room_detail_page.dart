import 'package:flutter/material.dart';

import '../data/local/db.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../domain/money.dart';
import '../domain/rules.dart';
import 'room_form_page.dart';
import 'status_colors.dart';

class RoomDetailPage extends StatelessWidget {
  const RoomDetailPage({super.key, required this.db, required this.roomId});
  final AppDb db;
  final String roomId;

  Future<void> _run(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } on DomainException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<RoomView?>(
      stream: db.watchRoomView(roomId),
      builder: (context, s) {
        final v = s.data;
        if (v == null) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: s.connectionState == ConnectionState.waiting
                  ? const CircularProgressIndicator()
                  : const Text('Habitación eliminada'),
            ),
          );
        }
        final r = v.room;
        String rate(int? c) => c == null ? '—' : formatSoles(c);
        return Scaffold(
          appBar: AppBar(
            title: Text('Habitación ${r.code}'),
            actions: [
              IconButton(
                tooltip: 'Editar',
                icon: const Icon(Icons.edit),
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => RoomFormPage(db: db, room: r))),
              ),
              IconButton(
                tooltip: 'Eliminar',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _confirmDelete(context, r),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Chip(
                label: Text(roomStatusLabel[v.status]!,
                    style: const TextStyle(color: Colors.white)),
                backgroundColor: roomStatusColor[v.status],
              ),
              ListTile(title: const Text('Piso'), trailing: Text('${r.floor}')),
              ListTile(title: const Text('Tipo'), trailing: Text(r.type.isEmpty ? '—' : r.type)),
              ListTile(title: const Text('Tarifa mensual'), trailing: Text(rate(r.monthlyRateCents))),
              ListTile(title: const Text('Tarifa por noche'), trailing: Text(rate(r.nightlyRateCents))),
              ListTile(title: const Text('Tarifa por hora'), trailing: Text(rate(r.hourlyRateCents))),
              if (r.notes.isNotEmpty) ListTile(title: const Text('Notas'), subtitle: Text(r.notes)),
              ListTile(
                title: const Text('Sincronización'),
                trailing: Text(syncStatusLabel[r.syncStatus]!),
              ),
              const Divider(),
              Text('Bloqueo manual', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Lista'),
                    selected: r.blockStatus == null,
                    onSelected: (_) => _run(context, () => db.setRoomBlock(r.id, null)),
                  ),
                  for (final b in RoomBlock.values)
                    ChoiceChip(
                      label: Text(roomBlockLabel[b]!),
                      selected: r.blockStatus == b,
                      onSelected: (_) => _run(context, () => db.setRoomBlock(r.id, b)),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmDelete(BuildContext context, Room r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('¿Eliminar habitación ${r.code}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _run(context, () async {
      await db.deleteRoom(r.id);
      if (context.mounted) Navigator.pop(context);
    });
  }
}
