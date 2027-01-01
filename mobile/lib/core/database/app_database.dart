import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../features/lock_engine/models.dart';
import '../platform/native_bridge.dart';
import '../utils/date_time_utils.dart';
import 'seed_questions.dart';

typedef _DatabaseRow = Map<String, Object?>;

/// Each DDL statement ends on its own line. A trigger is one statement even
/// when its BEGIN block contains several semicolons.
Iterable<String> schemaStatements(String sql) sync* {
  var statement = StringBuffer();
  var trigger = false;
  for (final raw in sql.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('--') || line.startsWith('PRAGMA ')) {
      continue;
    }
    if (line.startsWith('CREATE TRIGGER ')) trigger = true;
    statement.writeln(line);
    if (trigger ? line == 'END;' : line.endsWith(';')) {
      yield statement.toString();
      statement = StringBuffer();
      trigger = false;
    }
  }
  if (statement.isNotEmpty) throw const FormatException('Incomplete SQL');
}

// Keep the reserved wire label out of all user-entered fields. The actual
// missing value exists only inside the authenticated native envelope.
abstract final class ProfileContacts {
  static const reserved = 'focusguard:contact:absent:v1';
  static String phone(String input) =>
      input.trim().replaceAll(RegExp(r'[ ()-]'), '');
  static bool validEmail(String value) =>
      value.length <= 254 &&
      !value.contains(reserved) &&
      RegExp(
        r'^[^@\s\x00-\x1f]+@[^@\s\x00-\x1f]+\.[^@\s\x00-\x1f]+$',
      ).hasMatch(value);
  static bool validPhone(String value) =>
      RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(phone(value));
  static bool complete(String email, String number) =>
      validEmail(email) && validPhone(number);
}

class AppDatabase implements FocusApi {
  AppDatabase({
    this.bridge = const NativeBridge(),
    this.factory,
    this.location,
  });
  final NativeBridge bridge;
  final DatabaseFactory? factory;
  final String? location;
  static const _uuid = Uuid();
  static const name = 'focusguard.db';
  Future<Database>? _connection;
  bool _erasing = false;

  Future<Database> get database {
    if (_erasing) throw StateError('Erasure in progress');
    return _connection ??= _open();
  }

  Future<Database> _open() async {
    try {
      if (factory == null) await bridge.resumeErasure();
      final engine = factory ?? databaseFactory;
      final file = location ?? path.join(await engine.getDatabasesPath(), name);
      return await engine.openDatabase(
        file,
        options: OpenDatabaseOptions(
          version: 7,
          onConfigure: (db) async {
            await db.rawQuery('PRAGMA busy_timeout = 5000');
            await db.rawQuery('PRAGMA journal_mode = WAL');
            await db.execute('PRAGMA foreign_keys = ON');
            await db.execute('PRAGMA recursive_triggers = ON');
          },
          onCreate: (db, version) async {
            final schema = await rootBundle.loadString(
              'assets/data/schema.sql',
            );
            for (final sql in schemaStatements(schema)) {
              await db.execute(sql);
            }
            await _metadata(db);
            await seedQuestions(
              db,
              await rootBundle.loadString('assets/data/question_bank_v1.json'),
            );
          },
          onUpgrade: (db, from, to) async {
            if (from < 1 || from > 6 || to != 7) {
              throw StateError('Unsupported database version');
            }
            // sqflite wraps onUpgrade and user_version in one transaction.
            await db.execute('SAVEPOINT upgrade_v7');
            try {
              final ddl = await rootBundle.loadString('assets/data/schema.sql');
              for (final stmt in schemaStatements(
                ddl.substring(ddl.indexOf('-- Version ${from + 1}')),
              )) {
                await db.execute(stmt);
              }
              if (from == 1) await _metadata(db);
              await db.execute('RELEASE upgrade_v7');
            } catch (_) {
              await db.execute('ROLLBACK TO upgrade_v7');
              rethrow;
            }
          },
        ),
      );
    } catch (_) {
      _connection = null;
      rethrow;
    }
  }

  Future<void> _metadata(Database db) async {
    await db.insert('sync_metadata', {'singleton': 1, 'device_id': _uuid.v4()});
  }

  @override
  Future<void> register(Person profile, {String? profileId}) async {
    final mode = profile.mode;
    if ([
      profile.fullName,
      profile.email,
      profile.phone,
    ].any((v) => v.trim() == ProfileContacts.reserved)) {
      throw const FormatException('Reserved contact value');
    }
    final protected = await bridge.contacts([
      profile.fullName,
      profile.email.trim(),
      profile.phone.trim(),
    ], encrypt: true);
    await (await database).insert('user_profile', {
      'id': profileId ?? _uuid.v4(),
      'full_name': protected[0],
      'email': protected[1],
      'phone_number': protected[2],
      'age': profile.age,
      'protection_mode': mode.code,
      'is_onboarding_complete': 1,
    });
  }

  // Explicit cloud setup only. A display-profile save never calls this.
  Future<void> completeContacts(String email, String number) async {
    final address = email.trim(), phone = ProfileContacts.phone(number);
    if (!ProfileContacts.complete(address, phone)) {
      throw const FormatException('Invalid contacts');
    }
    final db = await database;
    // Never wait on the native storage queue while holding a SQLite write lock.
    final row = (await db.query('user_profile')).single;
    if (row['sync_status'] != 'PENDING') throw StateError('Already linked');
    final current = await bridge.contacts([
      for (final key in ['full_name', 'email', 'phone_number'])
        row[key] as String,
    ], encrypt: false);
    if ((ProfileContacts.validEmail(current[1]) && address != current[1]) ||
        (ProfileContacts.validPhone(current[2]) &&
            phone != ProfileContacts.phone(current[2]))) {
      throw StateError('Existing contact changed');
    }
    final sealed = await bridge.contacts([
      current[0],
      address,
      phone,
    ], encrypt: true);
    await db.transaction((tx) async {
      final latest = (await tx.query('user_profile')).single;
      if ([
        'id',
        'sync_status',
        'email',
        'phone_number',
      ].any((field) => row[field] != latest[field])) {
        throw StateError('Account contacts changed during setup');
      }
      await tx.update(
        'user_profile',
        {'email': sealed[1], 'phone_number': sealed[2]},
        where: 'id=?',
        whereArgs: [row['id']],
      );
    });
  }

  @override
  Future<List<Choice>> apps() => bridge.apps();

  @override
  Future<void> openSetting(String step) => bridge.openSetting(step);

  @override
  Future<void> budget(
    Choice app,
    int minutes,
    bool enabled,
    int extension,
  ) async {
    await bridge.checkTarget(app.packageId);
    final db = await database;
    await db.transaction((txn) async {
      final user = (await txn.query(
        'user_profile',
        columns: ['id'],
      )).single['id'];
      final now = DateTime.now();
      final rows = await txn.query(
        'app_limits',
        where: 'user_id=? AND package_name=?',
        whereArgs: [user, app.packageId],
      );
      await txn.delete(
        'restriction_removals',
        where: 'package_name=?',
        whereArgs: [app.packageId],
      );
      if (rows.isNotEmpty) {
        final old = rows.single;
        final due =
            old['next_date'] != null &&
            (old['next_date'] as String).compareTo(dateKey(now)) <= 0;
        final restore = old['deleted_at'] != null;
        final previous =
            old[due ? 'next_minutes' : 'daily_limit_minutes'] as int;
        final extra = old[due ? 'next_extension' : 'extension_minutes'] as int;
        final active = old[due ? 'next_active' : 'is_active'] == 1;
        final current = restore || minutes < previous ? minutes : previous;
        // When turning a rule off, its extension setting belongs to tomorrow's rule.
        final grant = restore || (enabled && extension < extra)
            ? extension
            : extra;
        final on = enabled || (!restore && active);
        final defer = current != minutes || grant != extension || on != enabled;
        await txn.update(
          'app_limits',
          {
            'daily_limit_minutes': current,
            'extension_minutes': grant,
            'is_active': on ? 1 : 0,
            'next_date': defer
                ? dateKey(DateTime(now.year, now.month, now.day + 1))
                : null,
            'next_minutes': defer ? minutes : null,
            'next_extension': defer ? extension : null,
            'next_active': defer ? (enabled ? 1 : 0) : null,
            'deleted_at': null,
            ..._modified,
          },
          where: 'id=?',
          whereArgs: [old['id']],
        );
      } else {
        await txn.insert('app_limits', {
          'id': _uuid.v4(),
          'user_id': user,
          'package_name': app.packageId,
          'app_label': app.label,
          'daily_limit_minutes': minutes,
          'tracking_since_ms': now.millisecondsSinceEpoch,
          'extension_minutes': extension,
          'is_active': enabled ? 1 : 0,
        });
      }
    });
    await bridge.rulesChanged();
  }

  _DatabaseRow get _modified => {
    'sync_status': 'PENDING',
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  };

  @override
  Future<void> removeRestrictions(
    Set<String> packages, {
    required bool now,
    String reason = 'Unspecified',
  }) async {
    if (packages.isEmpty) throw ArgumentError('Choose at least one app');
    final date = DateTime.now();
    await (await database).transaction((tx) async {
      for (final pkg in packages) {
        final row = (await tx.query(
          'app_limits',
          where: 'package_name=? AND deleted_at IS NULL',
          whereArgs: [pkg],
        )).single;
        if (!now) {
          await tx.insert('restriction_removals', {
            'package_name': pkg,
            'due_date': dateKey(DateTime(date.year, date.month, date.day + 1)),
            'reason': reason,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          continue;
        }
        await tx.delete(
          'urgent_removal_tags',
          where: 'package_name=?',
          whereArgs: [pkg],
        );
        if (reason != 'Unspecified') {
          await tx.insert('urgent_removal_tags', {
            'package_name': pkg,
            'removed_at': date.toUtc().toIso8601String(),
            'reason': reason,
          });
        }
        await tx.update(
          'app_limits',
          {
            ..._modified,
            'deleted_at': date.toUtc().toIso8601String(),
            'is_active': 0,
            'next_minutes': null,
            'next_active': null,
            'next_extension': null,
            'next_date': null,
          },
          where: 'id=?',
          whereArgs: [row['id']],
        );
      }
    });
    await bridge.rulesChanged();
  }

  @override
  Future<void> saveWindow(WindowRule rule) async {
    if (rule.packages.isEmpty ||
        rule.days.isEmpty ||
        rule.title.trim().isEmpty ||
        rule.days.any((d) => d < 1 || d > 7)) {
      throw ArgumentError('Invalid schedule');
    }
    await (await database).transaction((txn) async {
      var id = rule.id;
      if (id.isNotEmpty) {
        final old = (await _windows(txn)).singleWhere((w) => w.id == id);
        if (!setEquals(old.packages.toSet(), rule.packages.toSet())) {
          await _remove(txn, id);
          id = '';
        }
      }
      final creating = id.isEmpty;
      if (creating) id = _uuid.v4();
      final data = {
        'title': rule.title,
        'start_time_hhmm': clock(rule.startMinute),
        'end_time_hhmm': clock(rule.endMinute),
        'days_of_week': rule.days.join(','),
        'is_enabled': rule.enabled ? 1 : 0,
        ..._modified,
      };
      if (creating) {
        final user = (await txn.query('user_profile', columns: ['id'])).single;
        await txn.insert('focus_schedules', {
          'id': id,
          'user_id': user['id'],
          ...data,
        });
      } else {
        await txn.update(
          'focus_schedules',
          data,
          where: 'id=?',
          whereArgs: [id],
        );
        return;
      }
      for (final package in rule.packages) {
        final target = (await txn.query(
          'app_limits',
          columns: ['id'],
          where: 'package_name=? AND deleted_at IS NULL',
          whereArgs: [package],
        )).single;
        await txn.insert('schedule_apps', {
          'id': _uuid.v4(),
          'schedule_id': id,
          'limit_id': target['id'],
        });
      }
    });
    await bridge.rulesChanged();
  }

  @override
  Future<void> removeWindow(String id) async {
    await (await database).transaction((txn) => _remove(txn, id));
    await bridge.rulesChanged();
  }

  Future<void> _remove(Transaction txn, String id) async {
    final deleted = {
      'deleted_at': DateTime.now().toUtc().toIso8601String(),
      'sync_status': 'PENDING',
    };
    await txn.update(
      'schedule_apps',
      deleted,
      where: 'schedule_id=? AND deleted_at IS NULL',
      whereArgs: [id],
    );
    await txn.update(
      'focus_schedules',
      deleted,
      where: 'id=? AND deleted_at IS NULL',
      whereArgs: [id],
    );
  }

  @override
  Future<void> setWellness(Wellness settings) async {
    final count = await (await database).update('user_profile', {
      'remind': settings.remind ? 1 : 0,
      'bedtime_start': settings.startMinute,
      'bedtime_end': settings.endMinute,
      ..._modified,
    }, where: "protection_mode='GENTLE_WELLNESS'");
    if (count != 1) throw StateError('Wellness profile required');
  }

  int _minute(Object? hhmm) {
    final pair = (hhmm as String).split(':');
    return int.parse(pair.first) * 60 + int.parse(pair.last);
  }

  Future<List<WindowRule>> _windows(Transaction txn) async {
    final rows = await txn.rawQuery('''
      SELECT f.*, group_concat(a.package_name) packages
      FROM focus_schedules f JOIN schedule_apps s ON s.schedule_id=f.id
      JOIN app_limits a ON a.id=s.limit_id WHERE a.deleted_at IS NULL AND f.deleted_at IS NULL AND s.deleted_at IS NULL GROUP BY f.id ORDER BY f.title
    ''');
    return rows
        .map(
          (r) => WindowRule(
            id: r['id'] as String,
            title: r['title'] as String,
            startMinute: _minute(r['start_time_hhmm']),
            endMinute: _minute(r['end_time_hhmm']),
            days: (r['days_of_week'] as String)
                .split(',')
                .map(int.parse)
                .toList(),
            packages: (r['packages'] as String).split(','),
            enabled: r['is_enabled'] == 1,
          ),
        )
        .toList();
  }

  @override
  Future<Overview> overview() async {
    final db = await database;
    // Native work finishes before acquiring the snapshot transaction.
    final status = await bridge.refresh();
    final day = status['day'] as String;
    final dates = lastWeek(DateTime.parse(day));
    final scheduled = (status['scheduled'] as List<Object?>).toSet();
    final access = status['access'] == true;
    final usage = status['usage'] == true;
    final snapshot = await db.transaction((txn) async {
      final users = await txn.query(
        'user_profile',
        where: 'is_onboarding_complete=1',
      );
      final rows = await txn.rawQuery(
        '''
        SELECT a.*, EXISTS(SELECT 1 FROM restriction_removals r WHERE r.package_name=a.package_name) removing, d.used_seconds, d.granted_extension_seconds, d.overrun_ms,
               d.lives_remaining, d.is_partial
        FROM app_limits a LEFT JOIN daily_usage_logs d
          ON a.user_id=d.user_id AND a.package_name=d.package_name AND d.usage_date=?
        WHERE a.deleted_at IS NULL ORDER BY a.app_label COLLATE NOCASE
      ''',
        [day],
      );
      final totals = await txn.rawQuery(
        '''
        SELECT usage_date, sum(used_seconds) seconds, sum(extensions_count) grants
        FROM daily_usage_logs WHERE usage_date BETWEEN ? AND ? GROUP BY usage_date
      ''',
        [dates.first, day],
      );
      return (
        user: users.firstOrNull,
        limits: rows,
        windows: await _windows(txn),
        history: {for (final row in totals) row['usage_date'] as String: row},
      );
    });
    final p = snapshot.user;
    Person? profile;
    if (p != null) {
      final contact = await bridge.contacts([
        p['full_name'] as String,
        p['email'] as String,
        p['phone_number'] as String,
      ], encrypt: false);
      profile = Person(
        fullName: contact[0],
        email: contact[1],
        phone: contact[2],
        age: p['age'] as int,
      );
    }
    return Overview(
      vivo: status["vivo"] == true,
      monitor: MonitorSnapshot.decode(status["diagnostics"]),
      profile: profile,
      access: access,
      usage: usage,
      overlay: status['overlay'] == true,
      notifications: status['notifications'] == true,
      battery: status['battery'] == true,
      budgets: [
        for (final r in snapshot.limits)
          Budget(
            gate:
                (status['gates'] as Map<Object?, Object?>?)?[r['package_name']]
                    as String?,
            waitMs:
                (status['waits'] as Map<Object?, Object?>?)?[r['package_name']]
                    as int? ??
                0,
            app: Choice(
              packageId: r['package_name'] as String,
              label: r['app_label'] as String,
            ),
            removing: r['removing'] == 1,
            minutes: r['daily_limit_minutes'] as int,
            extension: r['extension_minutes'] as int,
            enabled: r['is_active'] == 1,
            secondsUsed: r['used_seconds'] as int? ?? 0,
            extraSeconds: r['granted_extension_seconds'] as int? ?? 0,
            overrunSeconds: (r['overrun_ms'] as int? ?? 0) ~/ 1000,
            lives: r['lives_remaining'] as int? ?? 3,
            scheduled: scheduled.contains(r['package_name']),
            partial: !access || !usage || r['is_partial'] == 1,
            nextMinutes: r['next_minutes'] as int?,
            nextExtension: r['next_extension'] as int?,
            nextEnabled: r['next_active'] == null
                ? null
                : r['next_active'] == 1,
          ),
      ],
      windows: snapshot.windows,
      wellness: Wellness(
        remind: p?['remind'] == 1,
        startMinute: p?['bedtime_start'] as int?,
        endMinute: p?['bedtime_end'] as int?,
      ),
      weekSeconds: [
        for (final d in dates) snapshot.history[d]?['seconds'] as int? ?? 0,
      ],
      weekGrants: [
        for (final d in dates) snapshot.history[d]?['grants'] as int? ?? 0,
      ],
      day: day,
    );
  }

  @override
  Future<void> erase() async {
    if (_erasing) return;
    _erasing = true;
    try {
      final connection = _connection;
      _connection = null;
      if (connection != null) await (await connection).close();
      await bridge.erase();
    } finally {
      _erasing = false;
    }
  }
}
