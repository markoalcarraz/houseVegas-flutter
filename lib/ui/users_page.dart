import 'package:flutter/material.dart';

import '../domain/enums.dart';
import '../domain/labels.dart';
import '../session.dart';
import 'widgets.dart';

/// Admin-only, online: user accounts live on the server.
class UsersPage extends StatefulWidget {
  const UsersPage({super.key});

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  late Future<List<Map<String, dynamic>>> _users = Session.of(context).api.users();

  void _reload() => setState(() => _users = Session.of(context).api.users());

  @override
  Widget build(BuildContext context) {
    final session = Session.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Usuarios')),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Nuevo usuario',
        onPressed: () => _edit(context),
        child: const Icon(Icons.person_add),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _users,
        builder: (context, s) {
          if (s.hasError) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('${s.error}', textAlign: TextAlign.center),
                TextButton(onPressed: _reload, child: const Text('Reintentar')),
              ]),
            );
          }
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          return ListView(children: [
            for (final u in s.data!)
              ListTile(
                leading: Icon(u['active'] == true ? Icons.person : Icons.person_off),
                title: Text(u['username'] as String),
                subtitle: Text('${userRoleLabel[UserRole.values.asNameMap()[u['role']]] ?? u['role']}'
                    '${u['active'] == true ? '' : ' · inactivo'}'),
                trailing: u['username'] == session.username ? const Text('Tú') : null,
                onTap: () => _edit(context, user: u),
              ),
          ]);
        },
      ),
    );
  }

  Future<void> _edit(BuildContext context, {Map<String, dynamic>? user}) async {
    final api = Session.of(context).api;
    final name = TextEditingController(text: user?['username'] as String?);
    final pass = TextEditingController();
    var role = UserRole.values.asNameMap()[user?['role']] ?? UserRole.operator;
    var active = user?['active'] as bool? ?? true;
    final form = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(user == null ? 'Nuevo usuario' : 'Editar ${user['username']}'),
          content: Form(
            key: form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (user == null)
                TextFormField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Usuario'),
                  validator: (v) => (v ?? '').trim().length < 3 ? 'Mínimo 3 caracteres' : null,
                ),
              TextFormField(
                controller: pass,
                obscureText: true,
                decoration: InputDecoration(
                    labelText: user == null ? 'Contraseña' : 'Nueva contraseña (opcional)'),
                validator: (v) {
                  if (user != null && (v ?? '').isEmpty) return null;
                  return (v ?? '').length < 8 ? 'Mínimo 8 caracteres' : null;
                },
              ),
              DropdownButtonFormField<UserRole>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Rol'),
                items: [for (final r in UserRole.values) DropdownMenuItem(value: r, child: Text(userRoleLabel[r]!))],
                onChanged: (v) => set(() => role = v!),
              ),
              if (user != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Activo'),
                  value: active,
                  onChanged: (v) => set(() => active = v),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () async {
                if (!form.currentState!.validate()) return;
                final ok = await guarded(
                  c,
                  () => user == null
                      ? api.createUser(name.text.trim(), pass.text, role.name)
                      : api.updateUser(user['id'] as String,
                          password: pass.text.isEmpty ? null : pass.text, role: role.name, active: active),
                );
                if (ok && c.mounted) Navigator.pop(c, true);
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) _reload();
  }
}
