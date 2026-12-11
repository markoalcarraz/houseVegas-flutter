import 'package:flutter/widgets.dart';

import 'data/local/db.dart';
import 'data/remote/api.dart';
import 'domain/enums.dart';

/// Logged-in user + server, persisted in sync_meta so the app reopens offline.
/// ponytail: token kept in the app's private SQLite (sandboxed); move to secure storage if devices are shared.
class Session extends ChangeNotifier {
  Session(this.db);

  final AppDb db;
  String serverUrl = '';
  String? token;
  String? username;
  UserRole? role;
  late String deviceId;

  bool get loggedIn => token != null;
  bool get isAdmin => role == UserRole.admin;
  Api get api => Api(serverUrl, token: token);

  Future<void> load() async {
    serverUrl = await db.getMeta('server_url') ?? '';
    token = await db.getMeta('token');
    username = await db.getMeta('username');
    role = UserRole.values.asNameMap()[await db.getMeta('role') ?? ''];
    deviceId = await db.getMeta('device_id') ?? uuid.v4();
    await db.setMeta('device_id', deviceId);
  }

  Future<void> login(String url, String user, String password) async {
    url = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (!url.startsWith('http://') && !url.startsWith('https://')) url = 'http://$url';
    final r = await Api(url).login(user.trim(), password);
    final newRole = UserRole.values.asNameMap()[r['role']];
    if (newRole == null) throw ApiException('Rol desconocido: ${r['role']}');
    serverUrl = url;
    token = r['token'] as String;
    username = r['username'] as String;
    role = newRole;
    await db.setMeta('server_url', serverUrl);
    await db.setMeta('token', token);
    await db.setMeta('username', username);
    await db.setMeta('role', role!.name);
    notifyListeners();
  }

  Future<void> logout() async {
    token = username = role = null;
    for (final k in ['token', 'username', 'role']) {
      await db.setMeta(k, null);
    }
    notifyListeners();
  }

  static Session of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionScope>()!.notifier!;
}

class SessionScope extends InheritedNotifier<Session> {
  const SessionScope({super.key, required Session session, required super.child}) : super(notifier: session);
}
