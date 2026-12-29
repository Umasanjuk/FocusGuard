import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'auth_client.dart';

typedef RowData = Map<String, Object?>;
const rules = ['app_limits', 'focus_schedules', 'schedule_apps'];
const logs = 'daily_usage_logs';
const ledger = 'unlock_attempts';
const questions = 'question_bank';
const tables = [...rules, logs, ledger];

const _localOnly =
    'SELECT package_name FROM local_reactivations WHERE server_deleted=1';
String _pending(String name) {
  const dirty = "sync_status='PENDING'";
  return switch (name) {
    'app_limits' => "$dirty AND package_name NOT IN ($_localOnly)",
    'schedule_apps' =>
      "$dirty AND (deleted_at IS NOT NULL OR limit_id NOT IN (SELECT id FROM app_limits WHERE package_name IN ($_localOnly)))",
    logs || ledger =>
      "$dirty AND package_name IN (SELECT package_name FROM app_limits WHERE deleted_at IS NULL AND package_name NOT IN ($_localOnly))",
    _ => dirty,
  };
}

// Covers a re-add racing a deletion already in flight during push.
Future<bool> _keepLocal(DatabaseExecutor t, Object? package) async =>
    await t.update(
      'local_reactivations',
      {'server_deleted': 1},
      where: 'package_name=?',
      whereArgs: [package],
    ) !=
    0;

class SyncService {
  SyncService(this.auth);
  final AuthClient auth;
  Future<void>? _running;
  Future<void> sync() => _running ??= _sync().whenComplete(() {
    _running = null;
  });

  Future<void> _sync() async {
    if (await auth.session() == null) return;
    final db = await auth.store.database;
    final meta = (await db.query('sync_metadata')).single;
    final snapshot = await db.transaction(
      (t) async => {
        for (final name in tables)
          name: await t.query(
            name,
            // The server requires a live parent for usage and attempts. Retain
            // unsent history locally when its restriction has been removed.
            where: _pending(name),
            orderBy: name == ledger ? 'attempted_ms' : null,
          ),
      },
    );
    final pending = [
      for (final name in tables)
        for (final row in snapshot[name]!) (name, row),
    ];
    final remapped = <String, String>{};
    // For a large offline backlog, establish measured time first. Apply
    // post-answer lives and cooldowns only after replaying the ledger.
    final split = pending.length > 200 && snapshot[ledger]!.isNotEmpty;
    final work = [
      ...pending,
      if (split)
        for (final row in snapshot[logs]!) (logs, row),
    ];
    for (var offset = 0; offset < work.length;) {
      // Never put a staged day and its final snapshot in the same request.
      final end = offset < pending.length ? pending.length : work.length;
      final chunk = work.sublist(offset, min(offset + 200, end));
      final batch = <String, List<RowData>>{};
      final staged = <Object?>{};
      for (final (i, (table, row)) in chunk.indexed) {
        final values = wire(table, row, remapped);
        if (split && table == logs && offset + i < pending.length) {
          staged.add(row['id']);
          values.removeWhere(
            (k, v) => [
              'cooldown_until_utc',
              'lives_remaining',
              'is_hard_locked',
            ].contains(k),
          );
        }
        (batch[table] ??= []).add(values);
      }
      final Json response;
      try {
        response =
            await auth.call(
                  'sync/push',
                  body: {'device_id': meta['device_id'], ...batch},
                )
                as Json;
      } on CloudError catch (e) {
        if (e.status == 409) {
          // Refresh revisions for retry while retaining unsent local edits.
          // Leave the cursor unchanged so the normal pull still receives all deltas.
          final latest = await auth.call('sync/pull') as Json;
          await db.transaction((t) async {
            for (final name in rules) {
              for (final rule in (latest[name] as List<dynamic>).cast<Json>()) {
                final deleted = rule['deleted_at'];
                if (name == 'app_limits' &&
                    deleted != null &&
                    await _keepLocal(t, rule['package_name'])) {
                  continue;
                }
                await t.update(
                  name,
                  {
                    'server_updated_at': rule['server_updated_at'],
                    if (deleted != null) ...{
                      'deleted_at': deleted,
                      'sync_status': 'SYNCED',
                    },
                  },
                  where: 'id=?',
                  whereArgs: [rule['id']],
                );
              }
            }
          });
        }
        rethrow;
      }
      final accepted = (response['accepted_ids'] as List<dynamic>)
          .cast<String>()
          .toSet();
      final mapping = (response['id_remappings'] as Json)
          .cast<String, String>();
      if (!setEquals(accepted, chunk.map((e) => e.$2['id']).toSet())) {
        throw const CloudError(409);
      }
      await db.transaction((t) async {
        await t.execute('PRAGMA defer_foreign_keys=ON');
        for (final (table, row) in chunk) {
          final key = row['id'] as String;
          if (staged.contains(key)) continue;
          final current = (await t.query(
            table,
            where: 'id=?',
            whereArgs: [key],
          )).single;
          final canonical = mapping[key] ?? remapped[key];
          final same = mapEquals(current, {
            ...row,
            if (table == 'schedule_apps') ...{
              for (final k in ['schedule_id', 'limit_id'])
                k: remapped[row[k]] ?? row[k],
            },
          });
          if (canonical != null && canonical != key) {
            if (table == 'app_limits' || table == 'focus_schedules') {
              final fk = table == 'app_limits' ? 'limit_id' : 'schedule_id';
              await t.update(
                'schedule_apps',
                {fk: canonical},
                where: '$fk=?',
                whereArgs: [key],
              );
            }
            await t.update(
              table,
              {'id': canonical},
              where: 'id=?',
              whereArgs: [key],
            );
          }
          if (same) {
            if (table == 'app_limits' && row['deleted_at'] == null) {
              await t.delete(
                'local_reactivations',
                where: 'package_name=?',
                whereArgs: [row['package_name']],
              );
            }
            await t.update(
              table,
              {'sync_status': 'SYNCED'},
              where: 'id=?',
              whereArgs: [canonical ?? key],
            );
          }
          remapped[key] = canonical ?? key;
        }
      });
      remapped.addAll(mapping);
      offset += chunk.length;
    }
    final cursor = meta['last_sync_cursor'] as String?;
    final delta =
        await auth.call(
              cursor == null
                  ? 'sync/pull'
                  : 'sync/pull?since=${Uri.encodeQueryComponent(cursor)}',
            )
            as Json;
    await applyDelta(db, delta);
    await auth.store.bridge.rulesChanged();
  }

  RowData wire(String table, RowData row, Map<String, String> aliases) {
    final out = Map.of(row)
      ..removeWhere(
        (key, _) => const {
          'user_id',
          'sync_status',
          'created_at',
          'updated_at',
          'observed_until_ms',
          'tracking_since_ms',
          'pending_question_id',
          'pending_attempt_id',
          'boot_count',
          'elapsed_ms',
          'attempted_at',
          'cooldown_boot',
          'cooldown_elapsed_ms',
          'overrun_ms',
        }.contains(key),
      );
    if (table == 'app_limits') {
      out['domains'] = jsonDecode(row['domains'] as String);
    }
    if (table == 'schedule_apps') {
      for (final k in ['schedule_id', 'limit_id']) {
        out[k] = aliases[out[k]] ?? out[k];
      }
    }
    return out;
  }
}

Future<void> applyDelta(Database db, Json delta) => db.transaction((t) async {
  final next = delta['next_cursor'] as String;
  final old =
      (await t.query('sync_metadata')).single['last_sync_cursor'] as String?;
  if (old != null && DateTime.parse(next).isBefore(DateTime.parse(old))) {
    throw const CloudError(409);
  }
  final owner = (await t.query('user_profile', columns: ['id'])).single['id'];
  for (final table in [questions, ...tables]) {
    for (final raw in (delta[table] as List<dynamic>).cast<Json>()) {
      if (table != 'schedule_apps' && raw['user_id'] != owner) {
        throw const CloudError(403);
      }
      final data = <String, Object?>{
        for (final e in raw.entries)
          e.key: e.value is bool ? (e.value == true ? 1 : 0) : e.value,
        'sync_status': 'SYNCED',
      };
      final key = data['id'];
      final existing = (await t.query(
        table,
        where: 'id=?',
        whereArgs: [key],
      )).firstOrNull;
      if (rules.contains(table) &&
          existing?['deleted_at'] != null &&
          data['deleted_at'] == null) {
        continue;
      }
      if (table == questions) {
        if (data['source_type'] != 'AI_STUDY_NOTE' ||
            existing?['source_type'] == 'BUILTIN') {
          throw const CloudError(403);
        }
      }
      if (table == 'app_limits') {
        if (data['deleted_at'] != null) {
          if (await _keepLocal(t, data['package_name'])) {
            continue;
          }
          data.addAll({
            'is_active': 0,
            'next_date': null,
            'next_minutes': null,
            'next_active': null,
            'next_extension': null,
          });
        }
        data['domains'] = jsonEncode(raw['domains'] ?? []);
        for (final k in [
          'next_date',
          'next_active',
          'next_minutes',
          'next_extension',
        ]) {
          data.putIfAbsent(k, () => null);
        }
        if (existing == null) {
          data['tracking_since_ms'] = DateTime.now().millisecondsSinceEpoch;
        }
      }
      if (table == ledger) {
        if (existing != null) continue;
        data.addAll({
          'elapsed_ms': 0,
          'boot_count': -2,
          'attempted_at': DateTime.fromMillisecondsSinceEpoch(
            data['attempted_ms'] as int,
            isUtc: true,
          ).toIso8601String(),
        });
      }
      if (table == logs) mergeUsage(data, existing);
      if (existing == null) {
        await t.insert(table, data);
      } else if (rules.contains(table) &&
          existing['sync_status'] == 'PENDING' &&
          data['deleted_at'] == null) {
        await t.update(
          table,
          {'server_updated_at': data['server_updated_at']},
          where: 'id=?',
          whereArgs: [key],
        );
      } else {
        await t.update(table, data, where: 'id=?', whereArgs: [key]);
      }
    }
  }
  await t.update('sync_metadata', {'last_sync_cursor': next});
});

void mergeUsage(RowData data, RowData? prior) {
  int value(RowData? r, String k) => r?[k] as int? ?? 0;
  int ms(RowData? r) =>
      value(r, 'used_seconds') * 1000 + value(r, 'used_remainder_ms');
  final used = max(ms(prior), ms(data));
  data['used_seconds'] = used ~/ 1000;
  data['used_remainder_ms'] = used % 1000;
  final lives = min(
    prior?['lives_remaining'] as int? ?? 3,
    data['lives_remaining'] as int,
  );
  data['lives_remaining'] = lives;
  data['is_hard_locked'] = lives == 0 ? 1 : 0;
  for (final k in [
    'granted_extension_seconds',
    'extensions_count',
    'is_partial',
  ]) {
    data[k] = max(value(prior, k), value(data, k));
  }
  final until = data['cooldown_until_utc'] as String?;
  final local = prior?['cooldown_until_utc'] as String?;
  if (until != null &&
      (local == null || DateTime.parse(until).isAfter(DateTime.parse(local)))) {
    data.addAll({'cooldown_boot': -2, 'cooldown_elapsed_ms': 0});
  } else {
    data.remove('cooldown_until_utc');
  }
  if (prior != null &&
      (lives != prior['lives_remaining'] ||
          data['extensions_count'] != prior['extensions_count'])) {
    data.addAll({'pending_attempt_id': null, 'pending_question_id': null});
  }
  if (prior?['sync_status'] == 'PENDING') data['sync_status'] = 'PENDING';
}
