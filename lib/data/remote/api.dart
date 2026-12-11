import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.message, [this.status]);
  final String message;
  final int? status;
  bool get unauthorized => status == 401;
  @override
  String toString() => message;
}

/// Thin client for the .NET API. Only used when the user explicitly syncs / logs in.
class Api {
  Api(this.baseUrl, {this.token, http.Client? client}) : _client = client ?? http.Client();

  final String baseUrl;
  final String? token;
  final http.Client _client;

  Future<Map<String, dynamic>> login(String username, String password) async =>
      await _send('POST', '/api/auth/login', {'username': username, 'password': password}) as Map<String, dynamic>;

  Future<List<Map<String, dynamic>>> push(String deviceId, List<Map<String, dynamic>> mutations) async {
    final r = await _send('POST', '/api/sync/push', {'deviceId': deviceId, 'mutations': mutations});
    return (r['results'] as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> pull(int since, {int limit = 500}) async =>
      await _send('GET', '/api/sync/pull?since=$since&limit=$limit') as Map<String, dynamic>;

  Future<List<Map<String, dynamic>>> users() async =>
      (await _send('GET', '/api/users') as List).cast<Map<String, dynamic>>();

  Future<void> createUser(String username, String password, String role) =>
      _send('POST', '/api/users', {'username': username, 'password': password, 'role': role});

  Future<void> updateUser(String id, {String? password, String? role, bool? active}) =>
      _send('PUT', '/api/users/$id', {'password': password, 'role': role, 'active': active});

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    final req = http.Request(method, Uri.parse('$baseUrl$path'))
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = 'application/json';
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    if (body != null) req.body = jsonEncode(body);

    final http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 30)));
    } on TimeoutException {
      throw ApiException('El servidor no respondió a tiempo');
    } catch (_) {
      throw ApiException('No se pudo conectar con el servidor ($baseUrl)');
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    }
    if (res.statusCode == 401 && path != '/api/auth/login') {
      throw ApiException('Sesión expirada: vuelve a iniciar sesión', 401);
    }
    if (res.statusCode == 429) throw ApiException('Demasiados intentos, espera un minuto', 429);
    throw ApiException(_errorMessage(res), res.statusCode);
  }

  static String _errorMessage(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    try {
      final j = jsonDecode(text);
      if (j is String) return j;
      if (j is Map && j['detail'] is String) return j['detail'] as String;
      if (j is Map && j['title'] is String) return j['title'] as String;
    } catch (_) {}
    return text.isEmpty ? 'Error del servidor (${res.statusCode})' : text;
  }
}
