import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../database/app_database.dart';
import '../../features/lock_engine/models.dart';

typedef Json = Map<String, dynamic>;

const cloudEndpoint = String.fromEnvironment('FOCUSGUARD_API');

Uri? cloudOrigin(String value) {
  if (!RegExp(
    r'^https://[a-zA-Z0-9.\-\[\]:]+/?$',
    caseSensitive: false,
  ).hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.authority.endsWith(':') ||
      value.endsWith(':') ||
      value.endsWith(':/')) {
    return null;
  }
  if (!uri.host.contains(':') &&
      uri.host
          .split('.')
          .any(
            (part) =>
                part.isEmpty ||
                part.length > 63 ||
                part.startsWith('-') ||
                part.endsWith('-'),
          )) {
    return null;
  }
  return uri;
}

final cloudEnabled = cloudOrigin(cloudEndpoint) != null;

enum Denial { eligibility, ownership, identity, contacts }

class CloudError implements Exception {
  final int status;
  final Denial? denial;
  const CloudError(this.status, [this.denial]);
}

class AuthClient {
  AuthClient(this.store, this.httpClient, {String endpoint = cloudEndpoint})
    : base = cloudOrigin(endpoint) ?? Uri();
  final AppDatabase store;
  final http.Client httpClient;
  final Uri base;
  Future<Json>? _rotation;

  Future<Json?> session() async {
    if (base.host.isEmpty) return null;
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
      throw CloudError(
        res.statusCode,
        res.statusCode == 403
            ? (path == 'study-notes/upload'
                  ? Denial.eligibility
                  : path.startsWith('sync/')
                  ? Denial.ownership
                  : null)
            : null,
      );
    }
    return jsonDecode(data);
  }

  Future<void> _save(Json value, String owner) async {
    if (value['profile_id'] != owner ||
        value['access_token'] is! String ||
        value['refresh_token'] is! String) {
      throw const CloudError(403, Denial.identity);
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
    if (base.host.isEmpty) throw const CloudError(0);
    final db = await store.database;
    final row = (await db.query('user_profile')).firstOrNull;
    if (row == null && !login) throw const CloudError(403, Denial.identity);
    final fields = row == null
        ? <String>[]
        : await store.bridge.contacts([
            for (final key in ['full_name', 'email', 'phone_number'])
              row[key] as String,
          ], encrypt: false);
    // Registration always uses the encrypted identity, never a login override
    // or the independent local display profile.
    final address = login
        ? (email ?? fields.elementAtOrNull(1) ?? '').trim()
        : fields[1];
    if (!ProfileContacts.validEmail(address) ||
        (!login &&
            (!ProfileContacts.validPhone(fields[2]) ||
                fields[0] == ProfileContacts.reserved))) {
      throw const CloudError(422, Denial.contacts);
    }
    final zone = await store.bridge.zone();
    final token =
        await _send(
              login ? 'auth/login' : 'auth/register',
              body: {
                'email': address,
                'password': password,
                if (!login) ...{
                  'profile_id': row!['id'],
                  'age': row['age'],
                  'timezone': zone,
                  'full_name': fields[0],
                  'phone_number': ProfileContacts.phone(fields[2]),
                },
              },
            )
            as Json;
    final owner = token['profile_id'] as String;
    if (row != null && row['id'] != owner) {
      throw const CloudError(403, Denial.identity);
    }
    var accountZone = zone;
    if (login) {
      final profile =
          await _send('profile/me', token: token['access_token'] as String)
              as Json;
      if (profile['id'] != owner ||
          row != null && row['age'] != profile['age']) {
        throw const CloudError(403, Denial.identity);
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
    if (user['id'] != pair['profile_id']) {
      throw const CloudError(403, Denial.identity);
    }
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
