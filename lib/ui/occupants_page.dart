import 'package:flutter/material.dart';

import '../data/local/contracts_ops.dart';
import '../data/local/db.dart';
import '../session.dart';
import 'widgets.dart';

class OccupantsPage extends StatelessWidget {
  const OccupantsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final db = Session.of(context).db;
    return Scaffold(
      appBar: AppBar(title: const Text('Ocupantes')),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Nuevo ocupante',
        onPressed: () => showOccupantDialog(context),
        child: const Icon(Icons.person_add),
      ),
      body: StreamBuilder<List<Occupant>>(
        stream: db.watchOccupants(),
        builder: (context, s) {
          final list = s.data ?? [];
          if (list.isEmpty) return const Center(child: Text('Sin ocupantes'));
          return ListView(children: [
            for (final o in list)
              ListTile(
                title: Text(o.fullName),
                subtitle: Text('${o.docType} ${o.docNumber}${o.phone.isEmpty ? '' : ' · ${o.phone}'}'),
                trailing: const Icon(Icons.edit),
                onTap: () => showOccupantDialog(context, occupant: o),
              ),
          ]);
        },
      ),
    );
  }
}

/// Create or edit an occupant. Returns the occupant id when saved.
Future<String?> showOccupantDialog(BuildContext context, {Occupant? occupant}) async {
  final db = Session.of(context).db;
  final form = GlobalKey<FormState>();
  final name = TextEditingController(text: occupant?.fullName);
  final doc = TextEditingController(text: occupant?.docNumber);
  final phone = TextEditingController(text: occupant?.phone);
  final email = TextEditingController(text: occupant?.email);
  var docType = occupant?.docType ?? 'DNI';
  String? id;
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(occupant == null ? 'Nuevo ocupante' : 'Editar ocupante'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: name,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Nombre completo'),
                textCapitalization: TextCapitalization.words,
                validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
              ),
              Row(children: [
                DropdownButton<String>(
                  value: docType,
                  items: [
                    for (final t in ['DNI', 'CE', 'PAS', 'RUC']) DropdownMenuItem(value: t, child: Text(t)),
                  ],
                  onChanged: (v) => set(() => docType = v!),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: doc,
                    decoration: const InputDecoration(labelText: 'Número de documento'),
                    validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
                  ),
                ),
              ]),
              TextFormField(
                controller: phone,
                decoration: const InputDecoration(labelText: 'Teléfono'),
                keyboardType: TextInputType.phone,
              ),
              TextFormField(
                controller: email,
                decoration: const InputDecoration(labelText: 'Correo'),
                keyboardType: TextInputType.emailAddress,
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () async {
              if (!form.currentState!.validate()) return;
              final ok = await guarded(c, () async {
                id = await db.saveOccupant(
                  id: occupant?.id,
                  fullName: name.text,
                  docType: docType,
                  docNumber: doc.text,
                  phone: phone.text,
                  email: email.text,
                );
              });
              if (ok && c.mounted) Navigator.pop(c);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
  return id;
}
