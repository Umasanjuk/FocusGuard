import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../database/app_database.dart';
import '../../features/lock_engine/models.dart';

typedef Json = Map<String, dynamic>;

class CloudError implements Exception {
  final int status;
  const CloudError(this.status);
}

class AuthClient {
  AuthClient(
    this.store,
    this.httpClient, {
    String endpoint = const String.fromEnvironment('FOCUSGUARD_API'),
  }) : base = Uri.parse(endpoint);
  final AppDatabase store;
  final http.Client httpClient;
  final Uri base;
  Future<Json>? _rotation;

  Future<Json?> session() async {
    final raw = await store.bridge.session();
    if (raw == null) return null;
    final value = jsonDecode(raw) as Json;
    return value['endpoint'] == base.toString() ? value : null;
  }

  Future<dynamic> _send(
    String path, {
    Json? body,
    Json? file,
    String? token,
  }) async {
    if (base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const CloudError(0);
    }
    final uri = base.resolve('/api/v1/$path');
    final http.BaseRequest request;
    if (file != null) {
      request = http.MultipartRequest('POST', uri)
        ..files.add(
          http.MultipartFile.fromBytes(
            'file',
            file['bytes'] as List<int>,
            filename: file['name'] as String,
            contentType: MediaType.parse(file['mime'] as String),
          ),
        );
    } else {
      final json = http.Request(body == null ? 'GET' : 'POST', uri);
      if (body != null) {
        json.headers['content-type'] = 'application/json';
        json.bodyBytes = utf8.encode(jsonEncode(body));
      }
      request = json;
    }
    request.followRedirects = false;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    final res = await httpClient
        .send(request)
        .timeout(const Duration(seconds: 30));
    final data = await res.stream.bytesToString().timeout(
      const Duration(seconds: 30),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw CloudError(res.statusCode);
    }
    return jsonDecode(data);
  }

  Future<void> _save(Json value, String owner) async {
    if (value['profile_id'] != owner ||
        value['access_token'] is! String ||
        value['refresh_token'] is! String) {
      throw const CloudError(403);
    }
    await store.bridge.saveSession(
      jsonEncode({
        'endpoint': base.toString(),
        'profile_id': owner,
        'access_token': value['access_token'],
        'refresh_token': value['refresh_token'],
      }),
    );
  }

  Future<void> link(
    String password, {
    bool login = false,
    String? email,
  }) async {
    final db = await store.database;
    final row = (await db.query('user_profile')).firstOrNull;
    if (row == null && !login) throw const CloudError(403);
    final fields = row == null
        ? <String>[]
        : await store.bridge.contacts([
            for (final key in ['full_name', 'email', 'phone_number'])
              row[key] as String,
          ], encrypt: false);
    final zone = await store.bridge.zone();
    final token =
        await _send(
              login ? 'auth/login' : 'auth/register',
              body: {
                'email': email ?? fields[1],
                'password': password,
                if (!login) ...{
                  'profile_id': row!['id'],
                  'age': row['age'],
                  'timezone': zone,
                  'full_name': fields[0],
                  'phone_number': fields[2],
                },
              },
            )
            as Json;
    final owner = token['profile_id'] as String;
    if (row != null && row['id'] != owner) throw const CloudError(403);
    var accountZone = zone;
    if (login) {
      final profile =
          await _send('profile/me', token: token['access_token'] as String)
              as Json;
      if (profile['id'] != owner ||
          row != null && row['age'] != profile['age']) {
        throw const CloudError(403);
      }
      accountZone = profile['timezone'] as String;
      if (row == null) {
        await store.register(
          Person(
            fullName: profile['full_name'] as String,
            email: profile['email'] as String,
            phone: profile['phone_number'] as String,
            age: profile['age'] as int,
          ),
          profileId: owner,
        );
      }
    }
    await db.update('sync_metadata', {'timezone': accountZone});
    await db.update(
      'user_profile',
      {'sync_status': 'SYNCED'},
      where: 'id=?',
      whereArgs: [owner],
    );
    await _save(token, owner);
  }

  Future<Json> _refresh(Json stale) async {
    final current = await session();
    if (current == null || current['profile_id'] != stale['profile_id']) {
      throw const CloudError(401);
    }
    if (current['refresh_token'] != stale['refresh_token']) return current;
    try {
      final next =
          await _send(
                'auth/refresh',
                body: {'refresh_token': current['refresh_token']},
              )
              as Json;
      await _save(next, current['profile_id'] as String);
      return next;
    } on CloudError catch (e) {
      if (e.status == 401) await store.bridge.saveSession(null);
      rethrow;
    }
  }

  Future<dynamic> call(String path, {Json? body, Json? file}) async {
    final pair = await session();
    if (pair == null) throw const CloudError(401);
    final user = (await (await store.database).query(
      'user_profile',
      columns: ['id'],
    )).single;
    if (user['id'] != pair['profile_id']) throw const CloudError(403);
    Future<dynamic> send(Json p) =>
        _send(path, body: body, file: file, token: p['access_token'] as String);
    try {
      return await send(pair);
    } on CloudError catch (e) {
      if (e.status != 401) rethrow;
      final next = await (_rotation ??= _refresh(pair).whenComplete(() {
        _rotation = null;
      }));
      return send(next);
    }
  }
}
