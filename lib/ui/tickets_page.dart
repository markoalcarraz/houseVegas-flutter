import 'package:flutter/material.dart';

import '../data/local/db.dart';
import '../data/local/maintenance_ops.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../session.dart';
import 'widgets.dart';

/// Open maintenance tickets across the building (body of the "Incidencias" tab).
class TicketsView extends StatelessWidget {
  const TicketsView({super.key});

  @override
  Widget build(BuildContext context) => const SingleChildScrollView(
        padding: EdgeInsets.all(12),
        child: TicketList(onlyOpen: true),
      );
}

class TicketList extends StatelessWidget {
  const TicketList({super.key, this.roomId, this.onlyOpen = false});
  final String? roomId;
  final bool onlyOpen;

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    return StreamBuilder<List<(MaintenanceTicket, String)>>(
      stream: db.watchTickets(roomId: roomId, onlyOpen: onlyOpen).asyncMap((ts) async {
        final codes = {for (final r in await db.select(db.rooms).get()) r.id: r.code};
        return [for (final t in ts) (t, codes[t.roomId] ?? '?')];
      }),
      builder: (context, s) {
        final list = s.data ?? [];
        if (list.isEmpty) return const Padding(padding: EdgeInsets.all(8), child: Text('Sin incidencias'));
        return Column(children: [
          for (final (t, code) in list)
            Card(
              child: ListTile(
                leading: Icon(
                  t.blocksRoom ? Icons.block : Icons.build,
                  color: t.priority == TicketPriority.high ? Colors.red : null,
                ),
                title: Text(roomId == null ? '$code · ${t.title}' : t.title),
                subtitle: Text('${ticketStatusLabel[t.status]} · prioridad ${ticketPriorityLabel[t.priority]!.toLowerCase()}'
                    '${t.description.isEmpty ? '' : '\n${t.description}'}'),
                isThreeLine: t.description.isNotEmpty,
                trailing: PopupMenuButton<TicketStatus>(
                  tooltip: 'Cambiar estado',
                  onSelected: (st) => guarded(context, () => db.setTicketStatus(t.id, st)),
                  itemBuilder: (_) => [
                    for (final st in TicketStatus.values)
                      if (st != t.status) PopupMenuItem(value: st, child: Text(ticketStatusLabel[st]!)),
                  ],
                ),
                onTap: () => showTicketDialog(context, roomId: t.roomId, ticket: t),
              ),
            ),
        ]);
      },
    );
  }
}

Future<void> showTicketDialog(BuildContext context, {required String roomId, MaintenanceTicket? ticket}) async {
  final db = Session.of(context).db;
  final title = TextEditingController(text: ticket?.title);
  final description = TextEditingController(text: ticket?.description);
  var priority = ticket?.priority ?? TicketPriority.medium;
  var blocks = ticket?.blocksRoom ?? false;
  final form = GlobalKey<FormState>();
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(ticket == null ? 'Nueva incidencia' : 'Editar incidencia'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: title,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Título'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
              ),
              TextFormField(
                controller: description,
                decoration: const InputDecoration(labelText: 'Descripción'),
                maxLines: 3,
              ),
              DropdownButtonFormField<TicketPriority>(
                initialValue: priority,
                decoration: const InputDecoration(labelText: 'Prioridad'),
                items: [
                  for (final p in TicketPriority.values) DropdownMenuItem(value: p, child: Text(ticketPriorityLabel[p]!)),
                ],
                onChanged: (v) => set(() => priority = v!),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Bloquea la habitación'),
                subtitle: const Text('Queda en mantenimiento hasta resolverla'),
                value: blocks,
                onChanged: (v) => set(() => blocks = v),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () async {
              if (!form.currentState!.validate()) return;
              final ok = await guarded(
                c,
                () => db.saveTicket(
                  id: ticket?.id,
                  roomId: roomId,
                  title: title.text,
                  description: description.text,
                  priority: priority,
                  blocksRoom: blocks,
                ),
              );
              if (ok && c.mounted) Navigator.pop(c);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}
